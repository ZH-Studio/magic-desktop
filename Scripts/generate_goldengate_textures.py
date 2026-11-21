#!/usr/bin/env python3
"""离线烘焙金门日落壁纸 v2 高真实度无缝 PBR 贴图集 → 7 级 mip 链 → ASTC 6×6 块文件。

共 6 张 1024×1024 RGBA 贴图（每张 7 级 mip：1024 → 16）：
  0. gg_rock_albedo     : Franciscan 青灰绿蛇纹岩/硅质岩 + 铁锈风化面 + 白色石英细脉 (RGB) + 粗糙度 (A)
  1. gg_rock_normal     : 深度交错构造节理裂槽切线法线 (RGB) + 裂缝深暗 AO (A)
  2. gg_cobble_albedo   : Marshall's Beach 紧密铺叠多色海滩鹅卵石群反照率 (RGB) + 粗糙度 (A)
  3. gg_cobble_normal   : 鹅卵石半球立体弧面法线 (RGB) + 石缝接触遮蔽 AO (A)
  4. gg_concrete_albedo : Fort Point Art Deco 风化混凝土木模浇筑纹与竖向水痕 (RGB) + 粗糙度 (A)
  5. gg_foam_lace       : 高反差海浪气泡丝网与飞溅水珠 (R=浓浪核, G=锐利网丝, B=飞溅水珠, A=湍流密度)
"""
import math, os, shutil, subprocess, sys
from pathlib import Path
import numpy as np
from PIL import Image

RESAMPLE = getattr(Image, "Resampling", Image).LANCZOS
SIZE = 1024
LEVELS = 7
BLOCK = 6
ASTC_HEADER = 16


def periodic_value_noise(n: int, freq: int, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    grid = rng.random((freq, freq), dtype=np.float32)
    idx = np.linspace(0, freq, n, endpoint=False, dtype=np.float32)
    i0 = np.floor(idx).astype(np.int32) % freq
    i1 = (i0 + 1) % freq
    f = idx - np.floor(idx)
    u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
    ux, uy = u[None, :], u[:, None]
    g00 = grid[i0[:, None], i0[None, :]]
    g10 = grid[i0[:, None], i1[None, :]]
    g01 = grid[i1[:, None], i0[None, :]]
    g11 = grid[i1[:, None], i1[None, :]]
    return (g00 * (1.0 - ux) + g10 * ux) * (1.0 - uy) + (g01 * (1.0 - ux) + g11 * ux) * uy


def periodic_fbm(n: int, base_freq: int, octaves: int, seed: int, ridged: bool = False) -> np.ndarray:
    total = np.zeros((n, n), dtype=np.float32)
    amp, norm, freq = 0.5, 0.0, base_freq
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


def periodic_voronoi_full(n: int, cells: int, seed: int):
    """返回 (d1, edge=d2-d1, cell_hash, dx_to_center, dy_to_center)"""
    rng = np.random.default_rng(seed)
    jitter = 0.12 + 0.76 * rng.random((cells, cells, 2), dtype=np.float32)
    cell_rnd = rng.random((cells, cells), dtype=np.float32)

    coords = np.linspace(0, cells, n, endpoint=False, dtype=np.float32)
    cy = np.floor(coords).astype(np.int32)
    cx = np.floor(coords).astype(np.int32)
    fy = coords - cy
    fx = coords - cx

    d1 = np.full((n, n), 1e9, dtype=np.float32)
    d2 = np.full((n, n), 1e9, dtype=np.float32)
    best_id = np.zeros((n, n), dtype=np.float32)
    best_dx = np.zeros((n, n), dtype=np.float32)
    best_dy = np.zeros((n, n), dtype=np.float32)

    for dy in (-1, 0, 1):
        ny = (cy + dy) % cells
        for dx in (-1, 0, 1):
            nx = (cx + dx) % cells
            px = dx + jitter[ny[:, None], nx[None, :], 0] - fx[None, :]
            py = dy + jitter[ny[:, None], nx[None, :], 1] - fy[:, None]
            # 椭球各向异性使卵石有自然长短轴
            ang = cell_rnd[ny[:, None], nx[None, :]] * math.pi
            ca, sa = np.cos(ang), np.sin(ang)
            rx = (px * ca + py * sa) * 1.12
            ry = (-px * sa + py * ca) * 0.88
            dist = np.sqrt(rx * rx + ry * ry)
            mask1 = dist < d1
            d2 = np.where(mask1, d1, np.minimum(d2, dist))
            d1 = np.where(mask1, dist, d1)
            cid = cell_rnd[ny[:, None], nx[None, :]]
            best_id = np.where(mask1, cid, best_id)
            best_dx = np.where(mask1, px, best_dx)
            best_dy = np.where(mask1, py, best_dy)

    return np.clip(d1, 0.0, 1.5), np.clip(d2 - d1, 0.0, 1.0), best_id, best_dx, best_dy


def normals_from_height(height: np.ndarray, strength: float):
    n = height.shape[0]
    dh_dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * (n * strength)
    dh_dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * (n * strength)
    nx, ny = -dh_dx, -dh_dy
    nz = np.ones_like(height)
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    return nx * inv, ny * inv, nz * inv


def build_rock_textures(n: int):
    print("正在烘焙 v2 Franciscan 青灰绿深裂隙海蚀岩 PBR 贴图...")
    yy, xx = np.meshgrid(
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        indexing="ij",
    )
    f1_a, edge_a, cid_a, _, _ = periodic_voronoi_full(n, 6, seed=101)
    f1_b, edge_b, cid_b, _, _ = periodic_voronoi_full(n, 15, seed=202)
    fbm_low = periodic_fbm(n, 6, 5, seed=303)
    fbm_med = periodic_fbm(n, 18, 4, seed=404)
    fbm_hi  = periodic_fbm(n, 48, 3, seed=409)

    # 两组交叉地质断层深裂纹（对照 4K 图 2 右下角岩石表面纵横交错的深黑裂槽！）
    warp1 = xx * 3.0 + yy * 1.4 + 0.18 * (fbm_low - 0.5)
    warp2 = xx * 1.2 - yy * 3.5 + 0.20 * (fbm_med - 0.5)
    fissure1 = np.exp(-np.abs(np.sin(warp1 * math.pi)) * 22.0)
    fissure2 = np.exp(-np.abs(np.sin(warp2 * math.pi + 1.1)) * 26.0)
    vor_crack = np.exp(-edge_a * 28.0) * 0.85 + np.exp(-edge_b * 34.0) * 0.55
    deep_fissure = np.clip(fissure1 * 0.85 + fissure2 * 0.70 + vor_crack * 0.90, 0.0, 1.0)

    # 岩石块状阶梯面 + 深 V 裂槽雕刻
    terraces = np.floor((fbm_low * 0.6 + cid_a * 0.4) * 6.0) / 6.0 * 0.25
    height = (1.0 - f1_a * 0.35) * 0.45 + terraces + fbm_med * 0.18 + fbm_hi * 0.07 - deep_fissure * 0.52
    nx, ny, nz = normals_from_height(height, strength=0.015)

    # 裂缝深处极低 AO（产生照片里锐利深邃的黑色岩石裂槽！）
    ao = np.clip((1.0 - deep_fissure * 0.88) * (0.68 + 0.32 * fbm_low), 0.06, 1.0)

    # 真实 Franciscan 岩性配色：青灰绿蛇纹岩/绿岩 + 板岩冷灰 + 铁锈暖褐斑 + 石英白细脉
    c_greenstone = np.array([0.19, 0.245, 0.235], dtype=np.float32)
    c_slate_grey = np.array([0.21, 0.225, 0.235], dtype=np.float32)
    c_dark_wet   = np.array([0.10, 0.110, 0.115], dtype=np.float32)
    c_warm_rust  = np.array([0.29, 0.195, 0.130], dtype=np.float32)

    albedo = c_greenstone[None, None, :] * (1.0 - fbm_low[:, :, None]) + c_slate_grey[None, None, :] * fbm_low[:, :, None]
    dark_patch = np.clip((cid_b - 0.45) * 1.8, 0.0, 1.0)[:, :, None]
    albedo = albedo * (1.0 - dark_patch * 0.45) + c_dark_wet[None, None, :] * (dark_patch * 0.45)

    rust_zone = np.clip((periodic_fbm(n, 8, 4, seed=707) - 0.54) * 2.8, 0.0, 1.0)[:, :, None]
    albedo = albedo * (1.0 - rust_zone * 0.48) + c_warm_rust[None, None, :] * (rust_zone * 0.48)

    # 白色细石英脉（穿过岩面）
    vein_raw = periodic_fbm(n, 8, 4, seed=808, ridged=True)
    vein = np.clip((vein_raw - 0.895) / 0.105, 0.0, 1.0) ** 1.8 * (1.0 - deep_fissure)
    albedo += np.array([0.26, 0.26, 0.24], dtype=np.float32)[None, None, :] * vein[:, :, None]

    # 裂槽内部涂暗并叠加高频矿物砂粒
    albedo *= ((0.22 + 0.78 * ao) * (0.86 + 0.28 * fbm_hi))[:, :, None]
    albedo = np.clip(albedo, 0.02, 0.95)
    rough = np.clip(0.56 + 0.26 * fbm_hi - 0.12 * deep_fissure, 0.18, 0.92)

    alb_u8 = np.zeros((n, n, 4), dtype=np.uint8)
    alb_u8[:, :, :3] = np.round(albedo * 255.0).astype(np.uint8)
    alb_u8[:, :, 3]  = np.round(rough * 255.0).astype(np.uint8)

    nrm_u8 = np.zeros((n, n, 4), dtype=np.uint8)
    nrm_u8[:, :, 0] = np.round((nx * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 1] = np.round((ny * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 2] = np.round((nz * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 3] = np.round(ao * 255.0).astype(np.uint8)
    return Image.fromarray(alb_u8, "RGBA"), Image.fromarray(nrm_u8, "RGBA")


def build_cobble_textures(n: int):
    print("正在烘焙 v2 Marshall's Beach 密集多色鹅卵石滩床 PBR 贴图...")
    # 大卵石层 (26x26 = ~676 颗/块) + 缝隙小卵石层 (52x52) 嵌套！
    d1_big, edge_big, cid_big, dx_b, dy_b = periodic_voronoi_full(n, 24, seed=3101)
    d1_sml, edge_sml, cid_sml, dx_s, dy_s = periodic_voronoi_full(n, 50, seed=3202)
    micro = periodic_fbm(n, 64, 3, seed=3303)

    # 每颗大鹅卵石的圆润球冠高度（边缘平滑落入石缝，石缝中露出小卵石）
    r_norm = np.clip(d1_big / (d1_big + edge_big * 0.85 + 1e-4), 0.0, 1.0)
    dome_big = np.sqrt(np.maximum(0.0, 1.0 - r_norm * r_norm)) * (0.72 + 0.28 * cid_big)

    r_sml = np.clip(d1_sml / (d1_sml + edge_sml * 0.85 + 1e-4), 0.0, 1.0)
    dome_sml = np.sqrt(np.maximum(0.0, 1.0 - r_sml * r_sml)) * 0.42

    use_small = dome_big < 0.20
    height = np.maximum(dome_big, dome_sml) + (micro - 0.5) * 0.05
    nx, ny, nz = normals_from_height(height, strength=0.018)

    # 石缝深度接触环境光遮蔽（让每颗鹅卵石粒粒分明、立体分离！）
    crevice_ao = np.clip(0.12 + 0.88 * (np.maximum(dome_big, dome_sml) ** 0.55), 0.10, 1.0)

    # 鹅卵石多矿物配色（对照 4K 图 3 右下角：青绿蛇纹石、深蓝灰玄武岩、暖赭砂岩、浅灰花岗岩）
    cid = np.where(use_small, cid_sml, cid_big)
    p_teal   = np.array([0.17, 0.25, 0.24], dtype=np.float32)
    p_basalt = np.array([0.12, 0.13, 0.15], dtype=np.float32)
    p_warm   = np.array([0.28, 0.21, 0.15], dtype=np.float32)
    p_granit = np.array([0.33, 0.32, 0.30], dtype=np.float32)

    albedo = np.zeros((n, n, 3), dtype=np.float32)
    m1 = cid < 0.32
    m2 = (cid >= 0.32) & (cid < 0.62)
    m3 = (cid >= 0.62) & (cid < 0.84)
    m4 = cid >= 0.84
    albedo[m1] = p_teal
    albedo[m2] = p_basalt
    albedo[m3] = p_warm
    albedo[m4] = p_granit

    # 部分鹅卵石带一条白色石英环带（图 3 右下角超级写实的小细节！）
    has_vein = (np.mod(cid * 97.0, 1.0) > 0.78)
    vein_line = np.exp(-np.abs(dx_b * 1.3 + dy_b * 0.8 - 0.05) * 28.0) * has_vein
    albedo += np.array([0.30, 0.29, 0.27], dtype=np.float32)[None, None, :] * vein_line[:, :, None]

    albedo *= ((0.28 + 0.72 * crevice_ao) * (0.85 + 0.30 * micro))[:, :, None]
    albedo = np.clip(albedo, 0.02, 0.95)
    rough = np.clip(0.36 + 0.32 * micro + 0.18 * (1.0 - crevice_ao), 0.20, 0.88)

    alb_u8 = np.zeros((n, n, 4), dtype=np.uint8)
    alb_u8[:, :, :3] = np.round(albedo * 255.0).astype(np.uint8)
    alb_u8[:, :, 3]  = np.round(rough * 255.0).astype(np.uint8)

    nrm_u8 = np.zeros((n, n, 4), dtype=np.uint8)
    nrm_u8[:, :, 0] = np.round((nx * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 1] = np.round((ny * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 2] = np.round((nz * 0.5 + 0.5) * 255.0).astype(np.uint8)
    nrm_u8[:, :, 3] = np.round(crevice_ao * 255.0).astype(np.uint8)
    return Image.fromarray(alb_u8, "RGBA"), Image.fromarray(nrm_u8, "RGBA")


def build_concrete_texture(n: int):
    print("正在烘焙 Fort Point Art Deco 风化混凝土贴图...")
    yy, _ = np.meshgrid(
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        np.linspace(0, 1, n, endpoint=False, dtype=np.float32),
        indexing="ij",
    )
    fbm_mottled = periodic_fbm(n, 8, 5, seed=1101)
    fbm_fine = periodic_fbm(n, 48, 3, seed=1202)
    streaks = periodic_fbm(n, 16, 4, seed=1303)
    streak_v = periodic_value_noise(n, 32, seed=1404) * 0.6 + periodic_value_noise(n, 64, seed=1405) * 0.4

    board_id = np.floor(yy * 28.0)
    board_tint = 0.94 + 0.11 * (np.sin(board_id * 12.9898) * 0.5 + 0.5)
    seam_y = np.abs(np.mod(yy * 28.0, 1.0) - 0.5) * 2.0
    seam_dark = 1.0 - 0.24 * (np.clip((seam_y - 0.88) / 0.12, 0.0, 1.0) ** 1.5)

    base_warm = np.array([0.62, 0.56, 0.48], dtype=np.float32)
    base_aged = np.array([0.45, 0.41, 0.36], dtype=np.float32)
    col = base_warm[None, None, :] * (1.0 - fbm_mottled[:, :, None] * 0.55) + base_aged[None, None, :] * (fbm_mottled[:, :, None] * 0.55)
    col *= (board_tint * seam_dark * (0.88 + 0.24 * fbm_fine) * (0.88 + 0.18 * streak_v * streaks))[:, :, None]
    col = np.clip(col, 0.08, 0.95)

    rough = np.clip(0.72 + 0.20 * fbm_fine - 0.10 * fbm_mottled, 0.40, 0.96)
    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, :3] = np.round(col * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(rough * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def build_foam_lace_texture(n: int):
    print("正在烘焙 v3 照片级多级蜂窝气泡蕾丝网与蓬松浪冠高度贴图...")
    # 三级尺度嵌套 Voronoi 气泡细胞网：大泡孔 (16x16) + 中泡孔 (38x38) + 细密微泡群 (88x88)
    d1_big, edge_big, cid_big, _, _ = periodic_voronoi_full(n, 16, seed=2101)
    d1_mid, edge_mid, cid_mid, _, _ = periodic_voronoi_full(n, 38, seed=2202)
    d1_sml, edge_sml, cid_sml, _, _ = periodic_voronoi_full(n, 88, seed=2303)
    turb_low = periodic_fbm(n, 6, 4, seed=2404)
    turb_med = periodic_fbm(n, 20, 4, seed=2455)
    micro    = periodic_fbm(n, 72, 3, seed=2505)

    # R 通道：浓密蓬松的菜花状翻滚浪冠泡沫簇（边缘呈细碎气泡颗粒阶跃，拒绝平滑烟雾感！）
    clump_field = turb_low * 0.52 + turb_med * 0.34 + micro * 0.24 - d1_mid * 0.18
    thick_core  = np.clip((clump_field - 0.42) * 3.4, 0.0, 1.0)
    thick_core  = (thick_core ** 0.75) * (0.78 + 0.22 * (cid_sml > 0.25))

    # G 通道：高锐度海面拉伸气泡蕾丝网（网眼中心 0.0 完全透出清澈海水，网丝锋利洁白，交汇节点微加粗！）
    strand_big = np.exp(-edge_big * 32.0)
    strand_mid = np.exp(-edge_mid * 36.0) * np.clip((edge_big - 0.02) * 14.0, 0.25, 1.0)
    strand_sml = np.exp(-edge_sml * 40.0) * np.clip(turb_med * 1.4 - 0.25, 0.0, 1.0)
    raw_web    = np.maximum(strand_big * 0.96, np.maximum(strand_mid * 0.82, strand_sml * 0.65))
    # 斑块调制使气泡网自然成片聚集而非全海面均匀铁丝网
    patch_mask = np.clip((turb_low * 0.7 + turb_med * 0.4 - 0.26) * 2.2, 0.0, 1.0)
    lace       = np.clip(raw_web * patch_mask * (0.75 + 0.35 * micro), 0.0, 1.0)

    # B 通道：离散针尖级微气泡与飞溅水珠星群
    droplet1 = np.exp(-(d1_sml * d1_sml) * 38.0) * (cid_sml > 0.52)
    droplet2 = np.clip((micro - 0.66) * 3.8, 0.0, 1.0) ** 1.4
    spray    = np.clip(droplet1 * 0.95 + droplet2 * 0.65, 0.0, 1.0)

    # A 通道：三维蓬松泡沫团微高度场（用于 Shader 法线凹凸，赋予厚白沫真实积雪/蛋白霜立体颗粒阴影！）
    dome_mid = np.sqrt(np.maximum(0.0, 1.0 - np.clip(d1_mid * 2.2, 0.0, 1.0) ** 2))
    foam_height = np.clip(thick_core * 0.55 + dome_mid * thick_core * 0.28 + lace * 0.22 + micro * 0.15, 0.0, 1.0)

    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, 0] = np.round(thick_core * 255.0).astype(np.uint8)
    rgba[:, :, 1] = np.round(lace * 255.0).astype(np.uint8)
    rgba[:, :, 2] = np.round(spray * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(foam_height * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def encode_astc_mips(img: Image.Image, name: str, dst_dir: Path, tmp_dir: Path, astcenc: str):
    cur = img
    total_bytes = 0
    for level in range(LEVELS):
        if level > 0:
            cur = cur.resize((max(SIZE >> level, 1), max(SIZE >> level, 1)), RESAMPLE)
        png_path = tmp_dir / f"{name}_mip{level}.png"
        astc_path = tmp_dir / f"{name}_mip{level}.astc"
        cur.save(png_path)
        subprocess.run([astcenc, "-cl", str(png_path), str(astc_path), f"{BLOCK}x{BLOCK}", "-medium"], check=True, stdout=subprocess.DEVNULL)
        bw = (cur.width + BLOCK - 1) // BLOCK
        bh = (cur.height + BLOCK - 1) // BLOCK
        raw = astc_path.read_bytes()[ASTC_HEADER:]
        assert len(raw) == bw * bh * 16
        (dst_dir / f"{name}_mip{level}.astc").write_bytes(raw)
        total_bytes += len(raw)
    print(f"  ✓ {name:20s} ({LEVELS} mips)  {total_bytes / 1024:.1f} KB")


def main():
    os.environ["PATH"] = f"{Path.home() / '.local/bin'}:{os.environ.get('PATH', '')}"
    astcenc = shutil.which("astcenc")
    if not astcenc:
        sys.exit("未找到 astcenc 二进制")

    dst_dir = Path("Sources/GoldenGate/GoldenGateRenderer/Resources/textures")
    dst_dir.mkdir(parents=True, exist_ok=True)
    for old in dst_dir.glob("*.astc"):
        old.unlink()

    tmp_dir = Path("/tmp/goldengate-astc-v2")
    shutil.rmtree(tmp_dir, ignore_errors=True)
    tmp_dir.mkdir(parents=True)

    rock_alb, rock_nrm = build_rock_textures(SIZE)
    cobble_alb, cobble_nrm = build_cobble_textures(SIZE)
    concrete_alb = build_concrete_texture(SIZE)
    foam_lace = build_foam_lace_texture(SIZE)

    for name, im in [
        ("gg_rock_albedo", rock_alb),
        ("gg_rock_normal", rock_nrm),
        ("gg_cobble_albedo", cobble_alb),
        ("gg_cobble_normal", cobble_nrm),
        ("gg_concrete_albedo", concrete_alb),
        ("gg_foam_lace", foam_lace),
    ]:
        encode_astc_mips(im, name, dst_dir, tmp_dir, astcenc)

    shutil.rmtree(tmp_dir, ignore_errors=True)
    print(f"全部 6 套 PBR 贴图烘焙完成 → {dst_dir}")


if __name__ == "__main__":
    main()
