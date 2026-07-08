#!/usr/bin/env python3
"""修复计划5.0 · T3 · 逐帧差分验收工具

对一段坠落录屏做相邻帧差分,输出"强变化像素占比"的尖峰列表,用于定位坠落中
"地图突然出现/消失"的那一帧。

诊断原理(本工具就是当日诊断用的那套方法):
  副本距离渐显(T1)后,远层应在全透明区之外无缝显形;任何一帧内冒出的高对比几何
  弹出,都会在相邻帧差里形成一个尖峰。逐帧算"强变化像素占比",取 均值+kσ 为阈值挑尖峰。
  全局曝光/整屏亮度类事件(整屏均匀变化)靠"空间弥散度"识别、单独归类、不算 pop,也不
  参与阈值统计(否则一次曝光闪就把 σ 撑大、把真 pop 淹掉——朴素 均值+kσ 的坑)。

用法:
  python3 tools/frame_diff.py 录屏.mp4                 # 喂视频,自动 ffmpeg 抽帧
  python3 tools/frame_diff.py --frames /tmp/lc_fall     # 或喂已有帧目录(如 _livecheck_fall.gd 的输出)
  python3 tools/frame_diff.py 录屏.mov --fps 15 --sigma 2.2 --pixel-thresh 24
  python3 tools/frame_diff.py 录屏.mov --montage /tmp/spikes.png   # 疑似 pop 帧拼图交 codex 复核

退出码:0=除全局事件外无尖峰(通过);2=有疑似几何弹出尖峰(看 montage 人工/codex 复核);1=用法/环境错误。
依赖:ffmpeg(抽帧)、numpy、Pillow。
"""

import argparse
import glob
import os
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image


def extract_frames(video: str, fps: float, width: int, workdir: str) -> None:
    """ffmpeg 按 fps 抽帧并缩到定宽(缩小=快且抹掉压缩噪点,不影响'突然出现'级别的大变化)。"""
    if not shutil.which("ffmpeg"):
        sys.exit("需要 ffmpeg:brew install ffmpeg")
    cmd = [
        "ffmpeg", "-loglevel", "error", "-i", video,
        "-vf", f"fps={fps},scale={width}:-1:flags=bilinear",
        os.path.join(workdir, "f%05d.png"), "-y",
    ]
    subprocess.run(cmd, check=True)


def load_frames(frame_dir: str, width: int):
    """读目录里排序好的 PNG,统一缩到定宽,返回 uint8 数组列表。"""
    paths = sorted(glob.glob(os.path.join(frame_dir, "*.png")))
    if not paths:
        sys.exit(f"帧目录里没有 PNG:{frame_dir}")
    frames = []
    for p in paths:
        im = Image.open(p).convert("RGB")
        if im.width != width:
            im = im.resize((width, max(1, round(im.height * width / im.width))))
        frames.append(np.asarray(im, dtype=np.uint8))
    # 尺寸对齐(录屏偶有奇偶行差一像素):裁到公共最小高
    h = min(f.shape[0] for f in frames)
    return [f[:h] for f in frames], paths


def block_spread(mask, grid, block_frac):
    """把变化掩码切成 grid×grid 块,返回"有显著变化的块"占比 = 空间弥散度。
    全局曝光:几乎每块都变(弥散≈1);局部 pop:变化聚在少数块(弥散小)。"""
    h, w = mask.shape
    gh, gw = h // grid, w // grid
    if gh == 0 or gw == 0:
        return float(mask.mean() > block_frac)
    m = mask[:gh * grid, :gw * grid].reshape(grid, gh, grid, gw)
    block_ratio = m.mean(axis=(1, 3))          # 每块内变化像素占比
    return float((block_ratio > block_frac).mean())


def analyze(frames, fps, pixel_thresh, sigma, global_spread, grid):
    """逐相邻帧算 强变化占比 + 弥散度 + 整屏亮度差;挑尖峰并按弥散度分 全局/局部。"""
    ratios, mean_deltas, spreads = [], [], []
    for a, b in zip(frames, frames[1:]):
        d = np.abs(b.astype(np.int16) - a.astype(np.int16)).max(axis=2)  # 每像素取通道最大变化
        mask = d > pixel_thresh
        ratios.append(float(mask.mean()))                                # 强变化像素占比
        mean_deltas.append(abs(float(b.mean()) - float(a.mean())))       # 整屏平均亮度位移(仅报告)
        spreads.append(block_spread(mask, grid, 0.15))                   # 变化的空间弥散度
    ratios = np.array(ratios)
    mean_deltas = np.array(mean_deltas)
    spreads = np.array(spreads)
    # 按"空间弥散度"分全局/曝光:变化几乎铺满整屏(每块都变)=全局;聚在局部=疑似 pop。
    # ⚠️ 用弥散度而非亮度位移判全局——一张又大又亮的局部"地图"也会大幅拉动整屏均值,
    #    用亮度位移会把它误判成曝光;弥散度只看"变化是否铺满",块状局部变化不会被误吞。
    # 全局事件不进尖峰阈值统计,否则一次曝光闪(占比≈1)就把 σ 撑大、淹没小而真的 pop
    #   (朴素 均值+kσ 的坑;也贴合验收口径"除曝光类全局事件外无任何尖峰")。
    is_global = spreads > global_spread
    base = ratios[~is_global]
    if base.size < 2:
        base = ratios
    thresh = float(base.mean() + sigma * base.std())
    floor = 0.02  # 绝对下限:静态视频里 σ≈0 时防止把压缩噪点当尖峰
    spikes = []
    for i, r in enumerate(ratios):
        if r <= max(thresh, floor):
            continue
        spikes.append({
            "pair": i,               # 第 i→i+1 帧对
            "t": (i + 1) / fps,      # 变化落在第 i+1 帧的时刻(秒)
            "ratio": float(r),
            "spread": float(spreads[i]),
            "mean_delta": float(mean_deltas[i]),
            "kind": "全局/曝光" if is_global[i] else "局部/疑似pop",
        })
    return ratios, mean_deltas, thresh, spikes


def make_montage(frames, spikes, paths, out_path, width):
    """把疑似 pop 帧(变化落地的那帧)拼成网格图,交人工/codex 判是不是'地图出现/消失'。"""
    idxs = [s["pair"] + 1 for s in spikes if s["kind"].startswith("局部")]
    if not idxs:
        return None
    from PIL import ImageDraw
    cols = min(4, len(idxs))
    rows = (len(idxs) + cols - 1) // cols
    fh = frames[0].shape[0]
    canvas = Image.new("RGB", (cols * width, rows * fh), (20, 20, 20))
    for k, fi in enumerate(idxs):
        tile = Image.fromarray(frames[fi])
        r, c = divmod(k, cols)
        canvas.paste(tile, (c * width, r * fh))
        ImageDraw.Draw(canvas).text((c * width + 4, r * fh + 4),
                                    os.path.basename(paths[fi]), fill=(255, 80, 80))
    canvas.save(out_path)
    return out_path


def main() -> int:
    ap = argparse.ArgumentParser(description="坠落录屏逐帧差分验收(修复计划5.0 T3)")
    ap.add_argument("video", nargs="?", help="录屏视频(mp4/mov...);或用 --frames 喂帧目录")
    ap.add_argument("--frames", help="已有帧目录(跳过 ffmpeg 抽帧)")
    ap.add_argument("--fps", type=float, default=15.0, help="抽帧帧率(默认 15)")
    ap.add_argument("--width", type=int, default=480, help="分析用缩放宽度(默认 480)")
    ap.add_argument("--pixel-thresh", type=int, default=24, help="判'强变化'的单像素通道差阈值(默认 24)")
    ap.add_argument("--sigma", type=float, default=2.2, help="尖峰阈值 = 均值 + 此×σ(默认 2.2)")
    ap.add_argument("--global-spread", type=float, default=0.6,
                    help="变化弥散度(变化块占比)超此=整屏级/曝光,归全局(默认 0.6)")
    ap.add_argument("--grid", type=int, default=8, help="弥散度网格分块数 GxG(默认 8)")
    ap.add_argument("--montage", help="疑似 pop 帧拼图输出路径(默认放视频/帧目录旁)")
    args = ap.parse_args()

    tmp = None
    try:
        if args.frames:
            frame_dir = args.frames
        elif args.video:
            tmp = tempfile.mkdtemp(prefix="framediff_")
            extract_frames(args.video, args.fps, args.width, tmp)
            frame_dir = tmp
        else:
            ap.error("给一个录屏视频,或用 --frames 指定帧目录")

        frames, paths = load_frames(frame_dir, args.width)
        if len(frames) < 3:
            sys.exit(f"帧太少({len(frames)}),至少 3 帧")

        ratios, mean_deltas, thresh, spikes = analyze(
            frames, args.fps, args.pixel_thresh, args.sigma,
            args.global_spread, args.grid)

        print(f"帧数={len(frames)} 时长≈{len(frames)/args.fps:.1f}s "
              f"占比 均值={ratios.mean():.4f} σ={ratios.std():.4f} 尖峰阈值={thresh:.4f}")
        local = [s for s in spikes if s["kind"].startswith("局部")]
        glob_ = [s for s in spikes if s["kind"].startswith("全局")]
        print(f"尖峰共 {len(spikes)}:局部/疑似pop {len(local)},全局/曝光 {len(glob_)}")
        for s in spikes:
            print(f"  t={s['t']:6.2f}s 占比={s['ratio']:.3f} 弥散={s['spread']:.2f} "
                  f"亮度位移={s['mean_delta']:5.2f} [{s['kind']}]")

        mont = args.montage
        if mont is None and local:
            base = args.frames or (args.video and os.path.splitext(args.video)[0]) or "framediff"
            mont = f"{base}_spikes.png"
        if local and mont:
            saved = make_montage(frames, spikes, paths, mont, args.width)
            if saved:
                print(f"疑似 pop 帧拼图 → {saved}(交 codex/人工判是否'地图出现/消失')")

        if local:
            print("结论:有疑似几何弹出尖峰,需复核 montage。"
                  "若确为'出现距离 > D_far'→回 T2 加层或调 D_far;若是全局误判→调大 --global-spread。")
            return 2
        print("结论:除全局/曝光事件外无尖峰 —— 通过。")
        return 0
    finally:
        if tmp and os.path.isdir(tmp):
            shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
