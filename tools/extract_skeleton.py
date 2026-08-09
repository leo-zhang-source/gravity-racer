#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""改进计划11.0 任务1:从《机械平衡骨架-运动模拟-v1.2.html》提取 SKELETON_DATA
→ assets/skeleton/skeleton_data.json(Godot 场景系、米制、×1400 后)。

用法: python3 tools/extract_skeleton.py [HTML路径]
默认 HTML 路径 = ~/Desktop/重力竞速/机械平衡骨架-运动模拟-v1.2.html

坐标约定(与源文件物理引擎注释一致):
  - 源数据单位 mm;verts 为"相对该件质心"的局部坐标;com / joint.anchor 为全局模型坐标。
  - 模型系→场景系映射 m2s: (x,y,z) → (x, z, -y)(det=+1 纯旋转,绕序不变)。
  - three.js 场景系与 Godot 同为右手 Y-up ⇒ m2s 后数值可直接用于 Godot。
  - SCALE = 1.4 = (mm→m ÷1000) × (放大 ×1400):mm 数值 ×1.4 即地图米数。
  - 面绕序:源为 three.js CCW=外表面;Godot 前面为顺时针,由 Godot 侧建 mesh 时反转,
    JSON 保持源绕序不动(本脚本用有向体积断言全件 CCW 外向)。

颜色(源 render.js 60-66 行运行时计算,此处按同公式预算为 hex):
  P0 #d8b25a(黄铜头)、P10 #c46a4a(紫铜尾)、
  P1..P9 = THREE.Color.setHSL(0.58-0.035*(i-1), 0.62, 0.55)(标准 CSS HSL→RGB,通道 int 截断)。
"""
import json
import math
import os
import sys

SCALE = 1.4
DEFAULT_HTML = os.path.expanduser("~/Desktop/重力竞速/机械平衡骨架-运动模拟-v1.2.html")
OUT_JSON = os.path.join(os.path.dirname(__file__), "..", "assets", "skeleton", "skeleton_data_sharp.json")  # 13.0:尖棱原始;round_blades.py 由此生成圆缘正式版

# ―――― 任务1 验收标尺(计划文档"数据速查"表) ――――
EXPECT_COUNTS = {0: (204, 408), 10: (151, 302)}  # 其余 P1-P9 = (311, 626)
EXPECT_P1_BBOX_M = (168.1, 7.0, 207.1)   # 三轴延展(无序对照,±0.1%)
EXPECT_HINGE_GAP_M = 13.3                # J1 起恒定(J0→J1 为 12.038mm 特例,计划口径)
EXPECT_THICK_M = 7.00                    # 叶片厚度 = 最小包围盒延展
# 轴向注:模型系叶片躺 x–z 平面、厚度沿模型 y ⇒ m2s 后厚度沿场景 Z(静止位形叶片竖立)。
# curl 预设 roll=90°(绕场景 X)把叶片转平:厚度→世界 Y=7m,即"可行驶平台"形态。
# 计划表格"168.1×7.0×207.1"是按分量顺序直乘写的期望,轴序与 m2s 实际不同,按无序三元组验收。


def m2s(p):
    return [p[0], p[2], -p[1]]


def scaled(p):
    return [round(c * SCALE, 6) for c in p]


def hue2rgb(a, b, t):
    if t < 0:
        t += 1
    if t > 1:
        t -= 1
    if t < 1 / 6:
        return a + (b - a) * 6 * t
    if t < 1 / 2:
        return b
    if t < 2 / 3:
        return a + (b - a) * 6 * (2 / 3 - t)
    return a


def hsl_hex(h, s, l):
    """复刻 THREE.Color.setHSL + getHexString(通道 ×255 后按 JS 位运算截断)。"""
    h = h % 1.0
    if s == 0:
        r = g = b = l
    else:
        p = l * (1 + s) if l <= 0.5 else l + s - l * s
        q = 2 * l - p
        r = hue2rgb(q, p, h + 1 / 3)
        g = hue2rgb(q, p, h)
        b = hue2rgb(q, p, h - 1 / 3)
    return "#%02x%02x%02x" % (int(r * 255), int(g * 255), int(b * 255))


def part_color(i, n):
    if i == 0:
        return "#d8b25a"
    if i == n - 1:
        return "#c46a4a"
    return hsl_hex(0.58 - 0.035 * (i - 1), 0.62, 0.55)


def signed_volume(verts, faces):
    v = 0.0
    for a, b, c in faces:
        va, vb, vc = verts[a], verts[b], verts[c]
        v += (va[0] * (vb[1] * vc[2] - vb[2] * vc[1])
              - va[1] * (vb[0] * vc[2] - vb[2] * vc[0])
              + va[2] * (vb[0] * vc[1] - vb[1] * vc[0]))
    return v / 6.0


def bbox(verts):
    lo = [min(v[i] for v in verts) for i in range(3)]
    hi = [max(v[i] for v in verts) for i in range(3)]
    return lo, hi


def stand_point(verts_scene, faces):
    """叶片面内可站立参考点(局部坐标):顶面(+Z 侧)面积加权质心,若落在材料外
    (月牙凹缺)则退化用最大三角形质心(必在材料内)。
    ⚠️ 质心(=局部原点)不可用——平衡骨架的月牙叶质心可在材料空洞上方
    (实测 P1 com 正上方射线无命中)。叶片为等厚挤出体,顶/底足印相同,
    同一 (x,y) 对 ±Z 面都有效。"""
    tris = []          # 顶面三角形(2D 投影 + z)
    best_area, best_c = -1.0, None
    acc = [0.0, 0.0, 0.0]
    total = 0.0
    for a_i, b_i, c_i in faces:
        a, b, c = verts_scene[a_i], verts_scene[b_i], verts_scene[c_i]
        # 面法线 z 分量(源 CCW 外向):取 +Z 顶面
        ab = [b[k] - a[k] for k in range(3)]
        ac = [c[k] - a[k] for k in range(3)]
        cr = [ab[1] * ac[2] - ab[2] * ac[1],
              ab[2] * ac[0] - ab[0] * ac[2],
              ab[0] * ac[1] - ab[1] * ac[0]]
        norm = math.sqrt(sum(x * x for x in cr))
        if norm < 1e-12 or cr[2] / norm < 0.9:
            continue
        area = norm / 2
        tris.append((a, b, c))
        total += area
        for k in range(3):
            acc[k] += area * (a[k] + b[k] + c[k]) / 3
        if area > best_area:
            best_area = area
            best_c = [(a[k] + b[k] + c[k]) / 3 for k in range(3)]
    centroid = [acc[k] / total for k in range(3)]

    def inside(p):
        for a, b, c in tris:
            d1 = (p[0] - b[0]) * (a[1] - b[1]) - (a[0] - b[0]) * (p[1] - b[1])
            d2 = (p[0] - c[0]) * (b[1] - c[1]) - (b[0] - c[0]) * (p[1] - c[1])
            d3 = (p[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (p[1] - a[1])
            neg = d1 < 0 or d2 < 0 or d3 < 0
            pos = d1 > 0 or d2 > 0 or d3 > 0
            if not (neg and pos):
                return True
        return False

    chosen = centroid if inside(centroid) else best_c
    return [round(c, 5) for c in chosen]


def main():
    html_path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_HTML
    src = open(html_path, encoding="utf-8").read()
    marker = "window.SKELETON_DATA = "
    i = src.find(marker)
    if i < 0:
        sys.exit("找不到 SKELETON_DATA 赋值——源文件结构变了?改用浏览器控制台导出 JSON。")
    j = src.find("</script>", i)
    data = json.loads(src[i + len(marker):j].rstrip().rstrip(";"))
    parts, joints = data["parts"], data["joints"]
    n = len(parts)

    fails = []

    def check(name, ok, detail):
        print("  [%s] %s: %s" % ("PASS" if ok else "FAIL", name, detail))
        if not ok:
            fails.append(name)

    print("== 任务1 验收:逐件顶点/面数 ==")
    out_parts = []
    for idx, p in enumerate(parts):
        nv, nf = len(p["verts"]), len(p["faces"])
        env, enf = EXPECT_COUNTS.get(idx, (311, 626))
        check("P%d 计数" % idx, (nv, nf) == (env, enf),
              "verts=%d/%d faces=%d/%d" % (nv, env, nf, enf))
        vol = signed_volume(p["verts"], p["faces"])
        check("P%d 绕序" % idx, vol > 0, "有向体积 %.1f mm³(>0=CCW 外向)" % vol)

        verts_scene = [scaled(m2s(v)) for v in p["verts"]]
        com_scene = scaled(m2s(p["com"]))
        lo, hi = bbox(verts_scene)
        size = [round(hi[k] - lo[k], 4) for k in range(3)]
        out_parts.append({
            "name": "P%d" % idx,
            "color": part_color(idx, n),
            "mass": p["mass"],
            "com": com_scene,              # 场景系全局,米(初始静止位形)
            "bbox_size": size,             # 场景系局部包围盒尺寸,米
            "stand": stand_point(verts_scene, p["faces"]),  # 顶面材料内站点(局部)
            "verts": verts_scene,          # 场景系局部(相对 com),米
            "faces": p["faces"],           # 源绕序(CCW 外向);Godot 建面时反转
        })
        print("    P%d bbox %.4g × %.4g × %.4g m  色 %s" %
              (idx, size[0], size[1], size[2], out_parts[idx]["color"]))

    print("== 任务1 验收:包围盒抽查(无序三元组,±0.1%) ==")
    p1 = sorted(out_parts[1]["bbox_size"])
    for got, exp in zip(p1, sorted(EXPECT_P1_BBOX_M)):
        rel = abs(got - exp) / exp
        check("P1 bbox %.1f" % exp, rel <= 0.001, "%.4f m vs %.1f m(偏 %.4f%%)" % (got, exp, rel * 100))
    # 厚度 = 最小包围盒延展(静止位形沿场景 Z;roll 90° 后为世界 Y)。
    # P0 头件含钳位销结构,单列不并入 7.00 断言。
    print("== 任务1 验收:厚度(最小延展) ==")
    for idx, p in enumerate(out_parts):
        t = min(p["bbox_size"])
        if idx == 0:
            print("    P0 厚度 %.4f m(头件含销/钳结构,如≠7.00 属实报数据,不判失败)" % t)
            continue
        check("P%d 厚度" % idx, abs(t - EXPECT_THICK_M) <= 0.001 * EXPECT_THICK_M, "%.4f m" % t)

    print("== 任务1 验收:铰距(J1 起恒定 13.3 m) ==")
    anchors = [scaled(m2s(jt["anchor"])) for jt in joints]
    for k in range(1, len(anchors) - 1):
        d = math.dist(anchors[k], anchors[k + 1])
        check("J%d→J%d" % (k, k + 1), abs(d - EXPECT_HINGE_GAP_M) <= 0.001 * EXPECT_HINGE_GAP_M,
              "%.4f m" % d)
    d01 = math.dist(anchors[0], anchors[1])
    print("    J0→J1 = %.4f m(源 12.038mm 特例,如实记录)" % d01)

    out = {
        "meta": {
            "source": os.path.basename(html_path),
            "scale": SCALE,
            "mapping": "(x,y,z)->(x,z,-y),再统一 ×1.4:mm→地图米",
            "units": "m",
            "notes": "verts 相对 com 局部;com/anchor 全局;faces 为源 CCW 外向绕序",
        },
        "parts": out_parts,
        "joints": [
            {"parent": jt["parent"], "child": jt["child"], "anchor": anchors[k]}
            for k, jt in enumerate(joints)
        ],
        # 默认 curl 预设 + 行波(源 render.js resetCurl/syncWave/loop 实测常数)
        "wave": {
            "base": [-0.26] + [-0.55] * 9,   # rad,10 铰初始角
            "amp_deg": 8.0,                   # 行波幅度(原观感)
            "freq_hz": 0.38,                  # 行波频率(原观感;周期≈2.63s)
            "dphase": 0.55,                   # 相位差 rad/节
            "tilt_deg": 32.0,                 # 挂架倾角(绕场景 Z 轴 -tilt)
            "roll_deg": 90.0,                 # 挂架滚转(绕场景 X 轴 +roll)
            "bob_m": round(10 * SCALE, 4),    # 头部竖直 bob 幅度(10mm×1400=14m,原观感)
            "clamp_world": scaled(m2s([10, 0, 0])),  # 钳位点(场景系,米)
            "limit_deg": 75.0,                # 关节限位 ±75°(运动学下 8°<75° 恒不触发,存档备查)
        },
        "env": {
            "background": "#10141c",
            "fog": "#10141c",
            "ground": "#1a202c",
            "ground_y": round(-175 * SCALE, 4),      # 源 GROUND_Y=-175mm
            "ground_radius": round(650 * SCALE, 4),  # 源地面圆盘半径 650mm
            "fog_near": round(700 * SCALE, 4),       # 源线性雾 700→1600mm
            "fog_far": round(1600 * SCALE, 4),
        },
    }

    out_path = os.path.abspath(OUT_JSON)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    print("== 写出 %s(%.1f KB) ==" % (out_path, os.path.getsize(out_path) / 1024))

    if fails:
        print("验收未过 %d 项: %s" % (len(fails), ", ".join(fails)))
        sys.exit(1)
    print("任务1 验收全部通过。")


if __name__ == "__main__":
    main()
