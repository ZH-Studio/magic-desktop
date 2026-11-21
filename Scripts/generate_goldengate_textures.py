#!/usr/bin/env python3
"""离线烘焙金门日落壁纸的四方连续无缝 PBR 贴图 → 7 级 mip 链 → ASTC 6×6 块文件。

生成 4 张 1024×1024 RGBA 贴图（每张 7 级 mip：1024 → 16）：
  0. gg_rock_albedo     : Franciscan 暗褐海蚀玄武岩/硅质岩反照率 (RGB) + 粗糙度 (A)
  1. gg_rock_normal     : Voronoi 裂面 + 节理裂隙切线法线 (RGB, -nrm 保真?) -> 统一线性 RGBA 编码 + 环境遮蔽 AO (A)
  2. gg_concrete_albedo : Fort Point Art Deco 风化混凝土木模浇筑纹 (RGB) + 粗糙度 (A)
  3. gg_foam_lace       : 海浪破碎气泡网纹 Lace Foam (R=浓浪核, G=网状拉丝, B=细碎气泡, A=综合密度)

所有噪声与 Voronoi 均在周期环面 [0,1)^2 上精确计算，保证 .repeat 采样 100% 零接缝。
"""
import math, os, shutil, subprocess, sys
from pathlib import Path
import numpy as np
from PIL import Image

RESAMPLE = getattr(Image, "Resampling", Image).LANCZOS
SIZE = 1024
LEVELS = 7       # 1024, 512, 256, 128, 64, 32, 16
BLOCK = 6
ASTC_HEADER = 16


def periodic_value_noise(n: int, freq: int, seed: int) -> np.ndarray:
    """生成严格四方连续 (tileable) 的二维平滑噪声，输出范围 [0, 1]"""
    rng = np.random.default_rng(seed)
    grid = rng.random((freq, freq), dtype=np.float32)
    idx = np.linspace(0, freq, n, endpoint=False, dtype=np.float32)
    i0 = np.floor(idx).astype(np.int32) % freq
    i1 = (i0 + 1) % freq
    f = idx - np.floor(idx)
    # Quintic Perlin fade
    u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
    ux = u[None, :]
    uy = u[:, None]
    g00 = grid[i0[:, None], i0[None, :]]
    g10 = grid[i0[:, None], i1[None, :]]
    g01 = grid[i1[:, None], i0[None, :]]
    g11 = grid[i1[:, None], i1[None, :]]
    nx0 = g00 * (1.0 - ux) + g10 * ux
    nx1 = g01 * (1.0 - ux) + g11 * ux
    return nx0 * (1.0 - uy) + nx1 * uy


def periodic_fbm(n: int, base_freq: int, octaves: int, seed: int, ridged: bool = False) -> np.ndarray:
    total = np.zeros((n, n), dtype=np.float32)
    amp = 0.5
    norm = 0.0
    freq = base_freq
    for o in range(octaves):
        v = periodic_value_noise(n, freq, seed + o * 97)
        if ridged:
            v = 1.0 - np.abs(v * 2.0 - 1.0)
            v = v * v
        total += v * amp
        norm += amp
        amp *= 0.5
        freq = min(freq * 2, n // 2)
    return total / max(norm, 1e-6)


def periodic_voronoi(n: int, cells: int, seed: int):
    """在周期环面上计算 F1（最近晶胞距离）与 F2-F1（晶界脊线距离），返回归一化 (f1, edge)"""
    rng = np.random.default_rng(seed)
    jitter = rng.random((cells, cells, 2), dtype=np.float32)
    coords = np.linspace(0, cells, n, endpoint=False, dtype=np.float32)
    cy = np.floor(coords).astype(np.int32)
    cx = np.floor(coords).astype(np.int32)
    fy = coords - cy
    fx = coords - cx

    d1 = np.full((n, n), 1e9, dtype=np.float32)
    d2 = np.full((n, n), 1e9, dtype=np.float32)

    for dy in (-1, 0, 1):
        ny = (cy + dy) % cells
        for dx in (-1, 0, 1):
            nx = (cx + dx) % cells
            px = dx + jitter[ny[:, None], nx[None, :], 0] - fx[None, :]
            py = dy + jitter[ny[:, None], nx[None, :], 1] - fy[:, None]
            dist = np.sqrt(px * px + py * py)
            mask1 = dist < d1
            d2 = np.where(mask1, d1, np.minimum(d2, dist))
            d1 = np.where(mask1, dist, d1)

    edge = np.clip(d2 - d1, 0.0, 1.0)
    return np.clip(d1, 0.0, 1.0), edge


def build_rock_textures(n: int):
    print("正在合成 Franciscan 海岸礁石 PBR 反照率与切线法线/AO 贴图...")
    yy, xx = np.meshgrid(
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        indexing="ij",
    )

    # 大尺度岩石节理面与裂隙
    f1_coarse, edge_coarse = periodic_voronoi(n, 7, seed=101)
    f1_med, edge_med = periodic_voronoi(n, 18, seed=202)
    fbm_low = periodic_fbm(n, 6, 5, seed=303)
    fbm_high = periodic_fbm(n, 24, 4, seed=404)
    cracks = periodic_fbm(n, 10, 4, seed=505, ridged=True)

    # 层理扭曲条带（Franciscan 硅质岩/杂砂岩标志性的倾斜褶皱沉积层）
    warp_u = xx + 0.16 * (fbm_low - 0.5)
    warp_v = yy + 0.16 * (periodic_fbm(n, 5, 4, seed=606) - 0.5)
    strata = 0.5 + 0.5 * np.sin((warp_u * 5.0 + warp_v * 3.0) * 2.0 * math.pi + fbm_high * 3.2)

    # 高度场：多面体折面 + 层理台阶 + 深度裂纹 + 矿物细颗粒
    facet_h = (1.0 - f1_coarse) * 0.48 + (1.0 - f1_med) * 0.22
    groove_coarse = np.clip(edge_coarse / 0.10, 0.0, 1.0) ** 0.65
    groove_med = np.clip(edge_med / 0.08, 0.0, 1.0) ** 0.75
    crack_carve = np.where(cracks > 0.74, 1.0 - (cracks - 0.74) / 0.26 * 0.65, 1.0)
    height = (facet_h + strata * 0.12 + fbm_high * 0.18) * (0.55 + 0.45 * groove_coarse) * (0.72 + 0.28 * groove_med) * crack_carve

    # 周期性中心差分计算法线
    dh_dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * (n * 0.011)
    dh_dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * (n * 0.011)
    nx = -dh_dx
    ny = -dh_dy
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len

    # AO 环境遮蔽（裂隙与晶界处变暗）
    ao = np.clip(0.35 + 0.65 * groove_coarse * groove_med * crack_carve * (0.75 + 0.25 * fbm_low), 0.12, 1.0)

    # 反照率：Marshall's Beach 深灰褐玄武岩/暗硅质岩 + 赭石氧化带 + 微石英脉
    c_dark_basalt = np.array([0.095, 0.088, 0.084], dtype=np.float32)
    c_warm_chert  = np.array([0.195, 0.138, 0.102], dtype=np.float32)
    c_cool_slate  = np.array([0.125, 0.132, 0.140], dtype=np.float32)
    c_ochre_rust  = np.array([0.265, 0.165, 0.098], dtype=np.float32)

    albedo = (
        c_dark_basalt[None, None, :] * (1.0 - strata)[:, :, None]
        + c_warm_chert[None, None, :] * strata[:, :, None]
    )
    slate_mix = np.clip((fbm_low - 0.42) * 2.2, 0.0, 1.0)[:, :, None]
    albedo = albedo * (1.0 - slate_mix * 0.55) + c_cool_slate[None, None, :] * (slate_mix * 0.55)

    rust_mask = np.clip((periodic_fbm(n, 8, 4, seed=707) - 0.58) * 3.0, 0.0, 1.0)[:, :, None]
    albedo = albedo * (1.0 - rust_mask * 0.45) + c_ochre_rust[None, None, :] * (rust_mask * 0.45)

    # 极细石英白脉（Franciscan 岩石真实地质特征）
    vein_field = periodic_fbm(n, 7, 4, seed=808, ridged=True)
    vein = np.clip((vein_field - 0.885) / 0.115, 0.0, 1.0) ** 2.0
    albedo += np.array([0.20, 0.19, 0.17], dtype=np.float32)[None, None, :] * vein[:, :, None] * 0.55

    # 矿物颗粒与 AO 烘焙进微暗部
    grain = 0.84 + 0.32 * periodic_fbm(n, 64, 3, seed=909)
    albedo *= (grain * (0.62 + 0.38 * ao))[:, :, None]
    albedo = np.clip(albedo, 0.02, 0.95)

    # 粗糙度：裂隙潮湿处偏低、风化凸面偏高
    roughness = np.clip(0.52 + 0.30 * fbm_high - 0.18 * (1.0 - groove_coarse), 0.18, 0.92)

    rock_albedo_rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rock_albedo_rgba[:, :, :3] = np.round(albedo * 255.0).astype(np.uint8)
    rock_albedo_rgba[:, :, 3] = np.round(roughness * 255.0).astype(np.uint8)

    rock_normal_rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rock_normal_rgba[:, :, 0] = np.round((nx * 0.5 + 0.5) * 255.0).astype(np.uint8)
    rock_normal_rgba[:, :, 1] = np.round((ny * 0.5 + 0.5) * 255.0).astype(np.uint8)
    rock_normal_rgba[:, :, 2] = np.round((nz * 0.5 + 0.5) * 255.0).astype(np.uint8)
    rock_normal_rgba[:, :, 3] = np.round(ao * 255.0).astype(np.uint8)

    return Image.fromarray(rock_albedo_rgba, "RGBA"), Image.fromarray(rock_normal_rgba, "RGBA")


def build_concrete_texture(n: int):
    print("正在合成 Fort Point Art Deco 风化混凝土贴图...")
    yy, xx = np.meshgrid(
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        indexing="ij",
    )
    fbm_mottled = periodic_fbm(n, 8, 5, seed=1101)
    fbm_fine = periodic_fbm(n, 48, 3, seed=1202)
    streaks = periodic_fbm(n, 16, 4, seed=1303)
    # 竖向海雾雨水流痕（拉长 x 频率、降低 y 频率）
    streak_v = periodic_value_noise(n, 32, seed=1404) * 0.6 + periodic_value_noise(n, 64, seed=1405) * 0.4

    # 水平木模板浇筑层纹（每块板约 1/24 高度）
    board_id = np.floor(yy * 24.0)
    board_tint = 0.94 + 0.12 * (np.sin(board_id * 12.9898) * 0.5 + 0.5)
    seam_y = np.abs(np.mod(yy * 24.0, 1.0) - 0.5) * 2.0
    seam_dark = 1.0 - 0.22 * (np.clip((seam_y - 0.88) / 0.12, 0.0, 1.0) ** 1.5)

    base_warm = np.array([0.64, 0.58, 0.50], dtype=np.float32)
    base_aged = np.array([0.48, 0.44, 0.39], dtype=np.float32)
    col = base_warm[None, None, :] * (1.0 - fbm_mottled[:, :, None] * 0.55) + base_aged[None, None, :] * (fbm_mottled[:, :, None] * 0.55)
    col *= (board_tint * seam_dark * (0.88 + 0.24 * fbm_fine) * (0.90 + 0.16 * streak_v * streaks))[:, :, None]
    col = np.clip(col, 0.08, 0.95)

    rough = np.clip(0.72 + 0.20 * fbm_fine - 0.10 * fbm_mottled, 0.40, 0.96)
    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, :3] = np.round(col * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(rough * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def build_foam_lace_texture(n: int):
    print("正在合成浅滩破碎海浪气泡网纹贴图 (Lace Foam)...")
    # 多尺度 Voronoi 晶界构成真实的海水表面张力泡沫网孔！
    _, edge_big = periodic_voronoi(n, 10, seed=2101)
    _, edge_mid = periodic_voronoi(n, 24, seed=2202)
    _, edge_sml = periodic_voronoi(n, 56, seed=2303)
    turb = periodic_fbm(n, 8, 5, seed=2404)
    micro = periodic_fbm(n, 64, 3, seed=2505)

    # R: 浓密翻滚浪头白沫核
    thick_core = np.clip((turb - 0.36) * 2.2, 0.0, 1.0) * (0.75 + 0.25 * micro)

    # G: 退潮网状拉丝白沫（晶界处为明亮泡沫丝，胞腔内部透明露出海水！）
    web_big = np.exp(-edge_big * 15.0)
    web_mid = np.exp(-edge_mid * 20.0)
    web_sml = np.exp(-edge_sml * 26.0)
    lace = np.clip(web_big * 0.85 + web_mid * 0.65 + web_sml * 0.40, 0.0, 1.0)
    lace *= np.clip(0.35 + 0.95 * turb, 0.0, 1.0)

    # B: 细碎气泡散点
    bubbles = np.clip((micro - 0.52) * 2.6, 0.0, 1.0) * (0.4 + 0.6 * web_sml)

    # A: 综合高度/不透明度权重
    alpha = np.clip(thick_core * 0.65 + lace * 0.75 + bubbles * 0.25, 0.0, 1.0)

    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, 0] = np.round(np.clip(thick_core, 0.0, 1.0) * 255.0).astype(np.uint8)
    rgba[:, :, 1] = np.round(np.clip(lace, 0.0, 1.0) * 255.0).astype(np.uint8)
    rgba[:, :, 2] = np.round(np.clip(bubbles, 0.0, 1.0) * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(alpha * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def encode_astc_mips(img: Image.Image, name: str, dst_dir: Path, tmp_dir: Path, astcenc: str):
    cur = img
    total_bytes = 0
    for level in range(LEVELS):
        if level > 0:
            w = max(SIZE >> level, 1)
            h = max(SIZE >> level, 1)
            cur = cur.resize((w, h), RESAMPLE)
        png_path = tmp_dir / f"{name}_mip{level}.png"
        astc_path = tmp_dir / f"{name}_mip{level}.astc"
        cur.save(png_path)
        subprocess.run(
            [astcenc, "-cl", str(png_path), str(astc_path), f"{BLOCK}x{BLOCK}", "-medium"],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        bw = (cur.width + BLOCK - 1) // BLOCK
        bh = (cur.height + BLOCK - 1) // BLOCK
        raw = astc_path.read_bytes()[ASTC_HEADER:]
        assert len(raw) == bw * bh * 16, f"{name} mip{level} size mismatch: {len(raw)} != {bw * bh * 16}"
        (dst_dir / f"{name}_mip{level}.astc").write_bytes(raw)
        total_bytes += len(raw)
    print(f"  ✓ {name:20s} ({LEVELS} mips, {SIZE}x{SIZE} → 16x16)  total {total_bytes / 1024:.1f} KB")


def main():
    os.environ["PATH"] = f"{Path.home() / '.local/bin'}:{os.environ.get('PATH', '')}"
    astcenc = shutil.which("astcenc")
    if not astcenc:
        sys.exit("未找到 astcenc 二进制")

    dst_dir = Path("Sources/GoldenGate/GoldenGateRenderer/Resources/textures")
    dst_dir.mkdir(parents=True, exist_ok=True)
    for old in dst_dir.glob("*.astc"):
        old.unlink()

    tmp_dir = Path("/tmp/goldengate-astc-build")
    shutil.rmtree(tmp_dir, ignore_errors=True)
    tmp_dir.mkdir(parents=True)

    rock_alb, rock_nrm = build_rock_textures(SIZE)
    concrete_alb = build_concrete_texture(SIZE)
    foam_lace = build_foam_lace_texture(SIZE)

    for name, im in [
        ("gg_rock_albedo", rock_alb),
        ("gg_rock_normal", rock_nrm),
        ("gg_concrete_albedo", concrete_alb),
        ("gg_foam_lace", foam_lace),
    ]:
        encode_astc_mips(im, name, dst_dir, tmp_dir, astcenc)

    shutil.rmtree(tmp_dir, ignore_errors=True)
    print(f"全部完成：产物已写入 {dst_dir}")


if __name__ == "__main__":
    main()
