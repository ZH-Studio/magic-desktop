#!/usr/bin/env python3
"""行星贴图 → 锐化 mip 链 → ASTC 6×6 块文件（一次性离线转换，产物提交仓库）。

锐化拓扑：每级从**未锐化**链降采样、仅输出副本单次锐化（防级联复利——
级联链上每多一级锐化，误差被下一级降采样+再锐化反复放大，实测 ~3.3dB/级）。

用法：
  python3 Scripts/convert_textures.py                    # 路线 1：2048×1024（残块全量上传）
  python3 Scripts/convert_textures.py --dims 1536x768    # 路线 2（回退）：全 mip 级 6 对齐
  python3 Scripts/convert_textures.py --src textures-src # jpg 源头迁移后

依赖：python3 + PIL/numpy（本机已有）；astcenc（GitHub release 二进制，brew 无此 formula——见 plan 校准记录附记）
门限：每级 astcenc 解码回环 PSNR 三级门限（按真机 LOD 可达性分级）——
     mip0-1 ≥ 34dB（内容底线）、mip2-5 ≥ 30dB（工作级防坍塌）、mip6-7 ≥ 24dB（深级防损坏 tripwire）；
     40dB 绝对门限经实测对 6×6(3.56bpp)+高频内容集不可达，质量验收由 GRS 探针/golden/实机目视承担（spec §4）
"""
import argparse, math, subprocess, sys, shutil
from pathlib import Path
import numpy as np
from PIL import Image, ImageFilter

RESAMPLE = getattr(Image, "Resampling", Image).LANCZOS
NAMES = ["2k_mercury", "2k_venus_atmosphere", "2k_earth_daymap", "2k_earth_clouds",
         "2k_mars", "2k_jupiter", "2k_saturn", "2k_uranus", "2k_neptune", "2k_moon"]
BLOCK = 6
LEVELS = 8
UNSHARP = dict(radius=2, percent=60, threshold=3)   # 调参一等公民：改完重跑即出新产物
UNSHARP_MIN_DIM = 64     # 小于 64 的级不锐化——64×32 级的 min 边与 radius 2 同量级，实测产生振铃把 ASTC 保真打崩（earth mip5 24.8dB）
PSNR_MIN_COARSE = 34.0   # mip0-1：内容底线（clouds/moon 高频内容 6×6 上限 ~38dB；这两级实际采样极少）
PSNR_MIN_WORK = 30.0     # mip2-5：工作级（真机 ppu≥2.4 的主采样区间）防坍塌门限
PSNR_MIN_DEEP = 24.0     # mip6-7：深级防损坏 tripwire（earth 深级内容极限 27.8-29.0 且真机不可达——
                         #   r=7 盘触达 LOD6 需 ppu≤1.14，真实显示器 ≥2.4；可达深级如月球全过 30）
ASTC_HEADER = 16         # astc 文件头（magic+块尺寸+图像尺寸），运行时不需要，剥掉


def psnr(a: np.ndarray, b: np.ndarray) -> float:
    mse = ((a.astype(float) - b.astype(float)) ** 2).mean()
    return 99.0 if mse == 0 else 10 * math.log10(255.0 ** 2 / mse)


def wrap_pad_resize(img: Image.Image, w: int, h: int, pad: int = 64) -> Image.Image:
    """水平环绕 pad 后缩放再裁剪——保住 u=0/1 接缝（s 采样为 .repeat）"""
    canvas = Image.new("RGB", (img.width + pad, img.height))
    canvas.paste(img, (0, 0))
    canvas.paste(img.crop((0, 0, pad, img.height)), (img.width, 0))
    scaled = canvas.resize((round(w * (img.width + pad) / img.width), h), RESAMPLE)
    return scaled.crop((0, 0, w, h))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dims", default="2048x1024")
    ap.add_argument("--src", default="Sources/WallpaperRenderer/Resources/textures")
    args = ap.parse_args()
    W, H = (int(x) for x in args.dims.split("x"))
    src, dst = Path(args.src), Path("Sources/WallpaperRenderer/Resources/textures")
    tmp = Path("/tmp/solar-mip")
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    if shutil.which("astcenc") is None:
        sys.exit("未找到 astcenc（PATH 中无此二进制——先装 GitHub release 版，见 docstring）")
    for stale in dst.glob("*_mip*.astc"):
        stale.unlink()

    for name in NAMES:
        base = Image.open(src / f"{name}.jpg").convert("RGB")
        if (base.width, base.height) != (W, H):
            base = wrap_pad_resize(base, W, H)   # 路线 2 降采样保接缝；升采样不会发生
        src_level = base          # 未锐化链：只作降采样源，锐化不前馈（级联会 ~3.3dB/级复利）
        for k in range(LEVELS):
            if k > 0:
                w, h = max(W >> k, 1), max(H >> k, 1)
                src_level = src_level.resize((w, h), RESAMPLE)
            level = src_level     # 输出副本：每级恰好一次锐化（叶子变换，非链式）
            if 0 < k and min(level.size) >= UNSHARP_MIN_DIM:
                level = level.filter(ImageFilter.UnsharpMask(**UNSHARP))
            png, astc, dec = tmp / f"{name}_{k}.png", tmp / f"{name}_{k}.astc", tmp / f"{name}_{k}_dec.png"
            level.save(png)
            subprocess.run(["astcenc", "-cl", str(png), str(astc), f"{BLOCK}x{BLOCK}", "-thorough"], check=True)
            subprocess.run(["astcenc", "-dl", str(astc), str(dec)], check=True)
            p = psnr(np.asarray(level), np.asarray(Image.open(dec).convert("RGB")))
            gate = PSNR_MIN_COARSE if k <= 1 else (PSNR_MIN_WORK if k <= 5 else PSNR_MIN_DEEP)
            if p < gate:
                sys.exit(f"PSNR 门限未过：{name} mip{k} = {p:.1f} dB < {gate}")
            bw, bh = -(-level.width // BLOCK), -(-level.height // BLOCK)
            raw = astc.read_bytes()[ASTC_HEADER:]
            if len(raw) != bw * bh * 16:
                sys.exit(f"块数不符：{name} mip{k} {len(raw)} != {bw * bh * 16}")
            (dst / f"{name}_mip{k}.astc").write_bytes(raw)
            print(f"{name:22s} mip{k}  {level.width:>4}x{level.height:<4} {len(raw):>7} B  PSNR {p:.1f} dB")
    print(f"完成：{len(NAMES)} 层 × {LEVELS} 级 → {dst}")


if __name__ == "__main__":
    main()
