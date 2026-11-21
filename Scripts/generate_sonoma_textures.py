#!/usr/bin/env python3
"""离线烘焙「索诺玛天际 (Sonoma Horizon)」无缝 PBR 贴图集 → 7 级 mip 链 → ASTC 6×6 裸块文件。

共 5 张 1024×1024 RGBA 贴图（每张 7 级 mip：1024 → 16）：
  0. sh_soil_grass_albedo : 索诺玛草甸微斑驳/火山红壤颗粒调制 (RGB) + 表面粗糙度 (A)
  1. sh_soil_grass_normal : 草叶丝绒微法线与土垄颗粒切线法线 (RGB) + 根部微孔遮蔽 AO (A)
  2. sh_foliage_clusters  : 红杉松针簇密度 (R) + 谷橡树叶片球高度 (G) + 叶片色相微偏 (B) + 次表面透光率 (A)
  3. sh_cloud_fog_fbm     : 大尺度游走云影 Gobo (R) + 中频平流谷雾团 (G) + 高频丝缕羽化 (B) + 层积云卷滚厚度 (A)
  4. sh_bark_wood         : 红杉纵向裂纹树皮 / 风化木栅栏与农舍石木纹理 (RGB) + 粗糙度 (A)
"""
import math
import os
import shutil
import subprocess
import sys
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
        v = periodic_value_noise(n, freq, seed + o * 101)
        if ridged:
            v = 1.0 - np.abs(v * 2.0 - 1.0)
            v = v * v
        total += v * amp
        norm += amp
        amp *= 0.5
        freq = min(freq * 2, n // 2)
    return total / max(norm, 1e-6)


def periodic_worley(n: int, cells: int, seed: int):
    rng = np.random.default_rng(seed)
    jitter = 0.14 + 0.72 * rng.random((cells, cells, 2), dtype=np.float32)
    cell_rnd = rng.random((cells, cells), dtype=np.float32)

    coords = np.linspace(0, cells, n, endpoint=False, dtype=np.float32)
    cy = np.floor(coords).astype(np.int32)
    cx = np.floor(coords).astype(np.int32)
    fy = coords - cy
    fx = coords - cx

    d1 = np.full((n, n), 1e9, dtype=np.float32)
    d2 = np.full((n, n), 1e9, dtype=np.float32)
    best_id = np.zeros((n, n), dtype=np.float32)

    for dy in (-1, 0, 1):
        ny = (cy + dy) % cells
        for dx in (-1, 0, 1):
            nx = (cx + dx) % cells
            px = dx + jitter[ny[:, None], nx[None, :], 0] - fx[None, :]
            py = dy + jitter[ny[:, None], nx[None, :], 1] - fy[:, None]
            dist = np.sqrt(px * px + py * py)
            mask = dist < d1
            d2 = np.where(mask, d1, np.minimum(d2, dist))
            d1 = np.where(mask, dist, d1)
            cid = cell_rnd[ny[:, None], nx[None, :]]
            best_id = np.where(mask, cid, best_id)
    return d1, np.maximum(d2 - d1, 0.0), best_id


def normal_from_height(h: np.ndarray, strength: float) -> np.ndarray:
    dx = (np.roll(h, -1, axis=1) - np.roll(h, 1, axis=1)) * (0.5 * strength)
    dy = (np.roll(h, -1, axis=0) - np.roll(h, 1, axis=0)) * (0.5 * strength)
    nx = -dx
    ny = -dy
    nz = np.ones_like(h)
    inv_len = 1.0 / np.sqrt(np.maximum(nx * nx + ny * ny + nz * nz, 1e-8))
    nrm = np.stack([nx * inv_len * 0.5 + 0.5, ny * inv_len * 0.5 + 0.5, nz * inv_len * 0.5 + 0.5], axis=-1)
    return np.clip(nrm, 0.0, 1.0)


def build_soil_grass_textures(n: int):
    print("正在烘焙 sh_soil_grass_albedo & sh_soil_grass_normal ...")
    macro = periodic_fbm(n, 6, 4, seed=3101)
    tufts = periodic_fbm(n, 28, 4, seed=3117)
    blades = periodic_fbm(n, 96, 3, seed=3137)
    pebbles, _, cid = periodic_worley(n, 56, seed=3163)

    # 自然中性偏暖草地/土壤细节调制贴图（Shader 中乘以地形坡向材质色，保证丰富微纹理而不偏脏）
    lush = np.array([0.42, 0.50, 0.24], dtype=np.float32)
    golden_grass = np.array([0.56, 0.52, 0.27], dtype=np.float32)
    red_loam = np.array([0.46, 0.28, 0.18], dtype=np.float32)

    mix_dry = np.clip((macro - 0.35) * 1.6, 0.0, 1.0)
    col = lush[None, None, :] * (1.0 - mix_dry[:, :, None]) + golden_grass[None, None, :] * mix_dry[:, :, None]
    soil_peek = np.clip((0.36 - tufts) * 2.2, 0.0, 1.0) * 0.35
    col = col * (1.0 - soil_peek[:, :, None]) + red_loam[None, None, :] * soil_peek[:, :, None]

    pebble_glint = np.exp(-(pebbles * pebbles) * 26.0) * (cid > 0.68) * 0.14
    detail = 0.82 + 0.34 * blades + pebble_glint
    col = np.clip(col * detail[:, :, None], 0.06, 0.96)
    rough = np.clip(0.74 + 0.18 * (1.0 - blades) - 0.08 * pebble_glint, 0.45, 0.96)

    alb = np.zeros((n, n, 4), dtype=np.uint8)
    alb[:, :, :3] = np.round(col * 255.0).astype(np.uint8)
    alb[:, :, 3] = np.round(rough * 255.0).astype(np.uint8)

    height = tufts * 0.50 + blades * 0.36 + np.exp(-pebbles * 6.0) * 0.14
    nrm_rgb = normal_from_height(height, strength=4.2)
    ao = np.clip(0.58 + 0.42 * (tufts * 0.6 + blades * 0.4), 0.28, 1.0)

    nrm = np.zeros((n, n, 4), dtype=np.uint8)
    nrm[:, :, :3] = np.round(nrm_rgb * 255.0).astype(np.uint8)
    nrm[:, :, 3] = np.round(ao * 255.0).astype(np.uint8)
    return Image.fromarray(alb, "RGBA"), Image.fromarray(nrm, "RGBA")


def build_foliage_clusters_texture(n: int):
    print("正在烘焙 sh_foliage_clusters ...")
    needle_sprays = periodic_fbm(n, 48, 4, seed=4101, ridged=True)
    needle_fine = periodic_fbm(n, 112, 3, seed=4129)
    oak_d1, oak_edge, oak_id = periodic_worley(n, 28, seed=4157)
    oak_sub_d1, _, _ = periodic_worley(n, 68, seed=4177)
    hue_var = periodic_fbm(n, 12, 4, seed=4201)

    # R: 红杉/冷杉分叉针叶束微结构
    redwood_cluster = np.clip(needle_sprays * 0.62 + needle_fine * 0.48 - 0.12, 0.0, 1.0)
    # G: 加州谷橡树蓬松团簇球冠微起伏高度
    oak_puff = np.sqrt(np.maximum(0.0, 1.0 - np.clip(oak_d1 * 1.45, 0.0, 1.0) ** 2))
    oak_leaf = np.sqrt(np.maximum(0.0, 1.0 - np.clip(oak_sub_d1 * 1.55, 0.0, 1.0) ** 2))
    oak_height = np.clip(oak_puff * 0.62 + oak_leaf * 0.38, 0.0, 1.0)
    # B: 叶片个体冷暖色相微扰（避免整棵树单调同色）
    leaf_tint = np.clip(hue_var * 0.68 + oak_id * 0.32, 0.0, 1.0)
    # A: 叶片边缘次表面散射透光率（薄叶缘高、深枝心低）
    sss = np.clip(0.30 + 0.48 * oak_height + 0.26 * needle_fine - 0.20 * np.exp(-oak_edge * 18.0), 0.08, 0.98)

    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, 0] = np.round(redwood_cluster * 255.0).astype(np.uint8)
    rgba[:, :, 1] = np.round(oak_height * 255.0).astype(np.uint8)
    rgba[:, :, 2] = np.round(leaf_tint * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(sss * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def build_cloud_fog_texture(n: int):
    print("正在烘焙 sh_cloud_fog_fbm ...")
    # R: 大尺度柔滑云隙投影掩码（Cloud Gobo）
    gobo_low = periodic_fbm(n, 3, 4, seed=5101)
    gobo_mid = periodic_fbm(n, 7, 3, seed=5119)
    cloud_gobo = np.clip((gobo_low * 0.72 + gobo_mid * 0.28 - 0.14) / 0.74, 0.0, 1.0)

    # G: Perlin-Worley 蓬松平流谷雾团密度
    w_big, _, _ = periodic_worley(n, 9, seed=5147)
    w_mid, _, _ = periodic_worley(n, 22, seed=5171)
    fbm_billow = periodic_fbm(n, 8, 5, seed=5197)
    worley_puff = 1.0 - np.clip(w_big * 0.68 + w_mid * 0.32, 0.0, 1.0)
    valley_fog = np.clip(fbm_billow * 0.64 + worley_puff * 0.46 - 0.16, 0.0, 1.0)

    # B: 高频丝缕风切羽化边缘（消除雾团圆钝感）
    wisps = periodic_fbm(n, 26, 4, seed=5227, ridged=True)
    fine_mist = periodic_fbm(n, 52, 3, seed=5261)
    wisp_field = np.clip(wisps * 0.58 + fine_mist * 0.42, 0.0, 1.0)

    # A: 天空低空层积云卷滚覆盖度（Stratocumulus Deck）
    deck_base = periodic_fbm(n, 5, 5, seed=5281)
    deck_cell, _, _ = periodic_worley(n, 14, seed=5303)
    stratocumulus = np.clip(deck_base * 0.70 + (1.0 - np.clip(deck_cell, 0.0, 1.0)) * 0.38 - 0.12, 0.0, 1.0)

    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, 0] = np.round(cloud_gobo * 255.0).astype(np.uint8)
    rgba[:, :, 1] = np.round(valley_fog * 255.0).astype(np.uint8)
    rgba[:, :, 2] = np.round(wisp_field * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(stratocumulus * 255.0).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA")


def build_bark_wood_texture(n: int):
    print("正在烘焙 sh_bark_wood ...")
    # 纵向拉伸树皮与风化木桩纤维
    rng = np.random.default_rng(6101)
    grid = rng.random((12, 96), dtype=np.float32)
    iy = np.linspace(0, 12, n, endpoint=False, dtype=np.float32)
    ix = np.linspace(0, 96, n, endpoint=False, dtype=np.float32)
    y0 = np.floor(iy).astype(np.int32) % 12
    y1 = (y0 + 1) % 12
    x0 = np.floor(ix).astype(np.int32) % 96
    x1 = (x0 + 1) % 96
    fy = iy - np.floor(iy)
    fx = ix - np.floor(ix)
    uy = (fy * fy * (3.0 - 2.0 * fy))[:, None]
    ux = (fx * fx * (3.0 - 2.0 * fx))[None, :]
    grain = (grid[y0[:, None], x0[None, :]] * (1.0 - ux) + grid[y0[:, None], x1[None, :]] * ux) * (1.0 - uy) + \
            (grid[y1[:, None], x0[None, :]] * (1.0 - ux) + grid[y1[:, None], x1[None, :]] * ux) * uy

    fissure = periodic_fbm(n, 32, 4, seed=6133, ridged=True)
    lichen = periodic_fbm(n, 18, 3, seed=6151)

    redwood_bark = np.array([0.33, 0.21, 0.16], dtype=np.float32)
    weathered_oak = np.array([0.44, 0.39, 0.33], dtype=np.float32)
    col = redwood_bark[None, None, :] * (1.0 - lichen[:, :, None] * 0.48) + weathered_oak[None, None, :] * (lichen[:, :, None] * 0.48)
    groove = 0.62 + 0.52 * (grain * 0.65 + fissure * 0.35)
    col = np.clip(col * groove[:, :, None], 0.05, 0.90)
    rough = np.clip(0.80 + 0.16 * (1.0 - grain), 0.55, 0.98)

    rgba = np.zeros((n, n, 4), dtype=np.uint8)
    rgba[:, :, :3] = np.round(col * 255.0).astype(np.uint8)
    rgba[:, :, 3] = np.round(rough * 255.0).astype(np.uint8)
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
        subprocess.run(
            [astcenc, "-cl", str(png_path), str(astc_path), f"{BLOCK}x{BLOCK}", "-medium"],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        bw = (cur.width + BLOCK - 1) // BLOCK
        bh = (cur.height + BLOCK - 1) // BLOCK
        raw = astc_path.read_bytes()[ASTC_HEADER:]
        assert len(raw) == bw * bh * 16
        (dst_dir / f"{name}_mip{level}.astc").write_bytes(raw)
        total_bytes += len(raw)
    print(f"  ✓ {name:24s} ({LEVELS} mips)  {total_bytes / 1024:.1f} KB")
    return total_bytes


def main():
    os.environ["PATH"] = f"{Path.home() / '.local/bin'}:{os.environ.get('PATH', '')}"
    astcenc = shutil.which("astcenc")
    if not astcenc:
        sys.exit("未找到 astcenc 二进制（需安装于 ~/.local/bin/astcenc）")

    dst_dir = Path("Sources/SonomaHorizon/SonomaHorizonRenderer/Resources/textures")
    dst_dir.mkdir(parents=True, exist_ok=True)
    for old in dst_dir.glob("*.astc"):
        old.unlink()

    tmp_dir = Path("/tmp/sonoma-astc-build")
    shutil.rmtree(tmp_dir, ignore_errors=True)
    tmp_dir.mkdir(parents=True)

    soil_alb, soil_nrm = build_soil_grass_textures(SIZE)
    foliage = build_foliage_clusters_texture(SIZE)
    cloud_fog = build_cloud_fog_texture(SIZE)
    bark_wood = build_bark_wood_texture(SIZE)

    grand_total = 0
    for name, im in [
        ("sh_soil_grass_albedo", soil_alb),
        ("sh_soil_grass_normal", soil_nrm),
        ("sh_foliage_clusters", foliage),
        ("sh_cloud_fog_fbm", cloud_fog),
        ("sh_bark_wood", bark_wood),
    ]:
        grand_total += encode_astc_mips(im, name, dst_dir, tmp_dir, astcenc)

    shutil.rmtree(tmp_dir, ignore_errors=True)
    print(f"全部完成：5 张 ASTC 6×6 PBR 贴图集共 {grand_total / (1024 * 1024):.2f} MB → {dst_dir}")


if __name__ == "__main__":
    main()
