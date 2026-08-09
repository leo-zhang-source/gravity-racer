#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""改进计划13.0 任务2:叶片圆缘化——skeleton_data_sharp.json(尖棱)→ skeleton_data.json(圆缘)。

⚠️ 实测修正(规则0 级):叶片不是宽平板,而是 ~3–7m 宽的细长弯带(P1 顶面积 1833m²/
周长 795m → 平均宽 4.6m)。计划的 rim=厚度/2=3.5m 需要"内缩 3.5 后仍有足印",带宽 < 7m
物理不成立(实测内缩后只剩销孔邻域 12×18m)。按计划"不过怎么办"的精神上位替代:

  逐件自适应 r = 满足"内缩核心回胀后覆盖 ≥90% 足印"的最大半径(≤ 板半厚 h)。
  实体 = (核心区 I_core × [−(h−r), +(h−r)]) ⊕ 球(r)   ——rounded_box 的任意足印推广:
    · 顶/底盖 = I_core @ z=±h(平顶只在核心脊上方,细带处趋于全圆截面)
    · 缘 = 四分之一弧(顶) + 竖直侧壁(高 2(h−r)) + 四分之一弧(底),沿 ∂I_core 扫掠
    · 解析法线 = normalize(p − clamp₃D(p, core)):q_xy=I_core 最近点(含内部),
      q_z=clamp(z, ±(h−r))——面/侧/缘/角一个公式连续覆盖(顶点扇保证多段线下连续)
  销孔保留为内圈圆缘;P0/P10 板半厚取顶面实测(2.27/2.62,±3.5 的销凸台细节被圆板取代)。

用法: python3 tools/round_blades.py
"""
import json
import math
import os

import numpy as np
import mapbox_earcut
from shapely.geometry import Polygon, MultiPolygon
from shapely.geometry.polygon import orient
from shapely.ops import unary_union

HERE = os.path.dirname(__file__)
SRC = os.path.join(HERE, "..", "assets", "skeleton", "skeleton_data_sharp.json")
DST = os.path.join(HERE, "..", "assets", "skeleton", "skeleton_data.json")

PRE_ROUND = 1.0        # 凹拐点预圆角半径(计划"不过怎么办"前置执行)
SIMPLIFY = 0.02        # ∂I_core 抽稀容差
ARC_SEGS = 4           # 四分之一弧段数(法线走解析,面片只管视觉/穿深)
QUAD_SEGS = 12         # shapely 圆弧离散
COVER_MIN = 0.90       # 回胀覆盖率下限
R_LADDER_STEP = 0.25   # r 自适应下探步长


def extract_footprint(verts, faces):
    """顶面(nz>0.9)三角形并集(带销孔)+ 板半厚。"""
    tris = []
    zmax = -1e9
    for a, b, c in faces:
        va, vb, vc = verts[a], verts[b], verts[c]
        ab = [vb[k] - va[k] for k in range(3)]
        ac = [vc[k] - va[k] for k in range(3)]
        cr = [ab[1] * ac[2] - ab[2] * ac[1],
              ab[2] * ac[0] - ab[0] * ac[2],
              ab[0] * ac[1] - ab[1] * ac[0]]
        norm = math.sqrt(sum(x * x for x in cr))
        if norm > 1e-12 and cr[2] / norm > 0.9:
            tris.append(Polygon([(va[0], va[1]), (vb[0], vb[1]), (vc[0], vc[1])]))
            zmax = max(zmax, va[2], vb[2], vc[2])
    region = unary_union(tris).buffer(0.001).buffer(-0.001)   # 焊缝
    return region, zmax


def pick_radius(closed, h):
    """自适应圆缘半径:内缩核心须 ①回胀覆盖 ≥90% 足印 ②不裂块(销孔颈最窄处内缩过头
    会断成岛,回胀后块间留 ~2r−w 裂缝,×10 下就是可掉落的 5m 沟)。取满足的最大 r ≤ h。"""
    n_src = len(closed.geoms) if isinstance(closed, MultiPolygon) else 1
    r = h
    while r >= 0.74:
        core = closed.buffer(-r, quad_segs=QUAD_SEGS)
        if not core.is_empty:
            n_core = len(core.geoms) if isinstance(core, MultiPolygon) else 1
            cover = core.buffer(r, quad_segs=QUAD_SEGS).area / closed.area
            if cover >= COVER_MIN and n_core == n_src:
                return r, core, cover
        r -= R_LADDER_STEP
    core = closed.buffer(-0.75, quad_segs=QUAD_SEGS)
    return 0.75, core, core.buffer(0.75).area / closed.area if not core.is_empty else 0.0


def ring_coords(ring, ccw):
    from shapely.geometry import LinearRing
    pts = list(LinearRing(ring).simplify(SIMPLIFY).coords)[:-1]
    area2 = sum(pts[i][0] * pts[(i + 1) % len(pts)][1] - pts[(i + 1) % len(pts)][0] * pts[i][1]
                for i in range(len(pts)))
    if (area2 > 0) != ccw:
        pts.reverse()
    return pts


def profile_rows(r, h):
    """圆角矩形剖面 [(外扩量 o, z, 法线剖面角权重(n_xy, n_z))]:顶弧→侧壁→底弧。"""
    rows = []
    zc = h - r
    for k in range(ARC_SEGS + 1):                      # 顶四分之一弧:a 0(顶)→90°(侧)
        a = math.pi / 2 * k / ARC_SEGS
        rows.append((r * math.sin(a), zc + r * math.cos(a), math.sin(a), math.cos(a)))
    if zc > 1e-6:
        rows.append((r, -zc, 1.0, 0.0))                # 侧壁下端(上端=顶弧末行)
    for k in range(1, ARC_SEGS + 1):                   # 底四分之一弧
        a = math.pi / 2 * k / ARC_SEGS
        rows.append((r * math.cos(a), -zc - r * math.sin(a), math.cos(a), -math.sin(a)))
    return rows


def mesh_polygon(poly, r, h):
    """单个核心多边形(可带孔)→ (verts, faces, normals, rings)。CCW=外向。"""
    shell = ring_coords(poly.exterior.coords, True)
    holes = [ring_coords(i.coords, False) for i in poly.interiors]
    rings = [shell] + holes
    rows = profile_rows(r, h)

    verts, faces, vnorms = [], [], []

    def vid(p, n):
        verts.append([round(p[0], 5), round(p[1], 5), round(p[2], 5)])
        vnorms.append([round(n[0], 5), round(n[1], 5), round(n[2], 5)])
        return len(verts) - 1

    # 盖(earcut 带孔)
    flat = []
    ring_ends = []
    for rg in rings:
        flat.extend(rg)
        ring_ends.append(len(flat))
    arr = np.array(flat, dtype=np.float64).reshape(-1, 2)
    tris = mapbox_earcut.triangulate_float64(arr, np.array(ring_ends, dtype=np.uint32))
    top_ids = [vid((p[0], p[1], h), (0, 0, 1)) for p in flat]
    bot_ids = [vid((p[0], p[1], -h), (0, 0, -1)) for p in flat]
    for t in range(0, len(tris), 3):
        a, b, c = int(tris[t]), int(tris[t + 1]), int(tris[t + 2])
        faces.append([top_ids[a], top_ids[b], top_ids[c]])
        faces.append([bot_ids[a], bot_ids[c], bot_ids[b]])

    # 缘扫掠(顶弧+侧壁+底弧),法线=解析剖面法线(平滑着色)
    for rg in rings:
        n_pts = len(rg)
        normals = []
        for j in range(n_pts):
            p_prev = rg[j - 1]
            p_next = rg[(j + 1) % n_pts]
            tx, ty = p_next[0] - p_prev[0], p_next[1] - p_prev[1]
            ln = math.hypot(tx, ty) or 1.0
            normals.append((ty / ln, -tx / ln))
        ring_ids = []
        for j in range(n_pts):
            col = []
            for o, z, nxy, nz in rows:
                col.append(vid((rg[j][0] + normals[j][0] * o, rg[j][1] + normals[j][1] * o, z),
                               (normals[j][0] * nxy, normals[j][1] * nxy, nz)))
            ring_ids.append(col)
        for j in range(n_pts):
            j2 = (j + 1) % n_pts
            for k in range(len(rows) - 1):
                a = ring_ids[j][k]
                b = ring_ids[j2][k]
                c = ring_ids[j2][k + 1]
                d2 = ring_ids[j][k + 1]
                # 剖面行自顶向底(k 向下),CCW 环 × 向下 → 外向须逆转四边形
                faces.append([a, c, b])
                faces.append([a, d2, c])

    return verts, faces, vnorms, rings


def signed_volume(verts, faces):
    v = 0.0
    for a, b, c in faces:
        va, vb, vc = verts[a], verts[b], verts[c]
        v += (va[0] * (vb[1] * vc[2] - vb[2] * vc[1])
              - va[1] * (vb[0] * vc[2] - vb[2] * vc[0])
              + va[2] * (vb[0] * vc[1] - vb[1] * vc[0]))
    return v / 6.0


def main():
    d = json.load(open(SRC, encoding="utf-8"))
    total = 0
    for idx, p in enumerate(d["parts"]):
        footprint, h = extract_footprint(p["verts"], p["faces"])
        closed = footprint.buffer(PRE_ROUND, quad_segs=QUAD_SEGS) \
                          .buffer(-PRE_ROUND, quad_segs=QUAD_SEGS)
        r, core, cover = pick_radius(closed, h)
        if core.is_empty:
            print("P%d 核心退化,保留尖棱(技术债)" % idx)
            continue
        polys = list(core.geoms) if isinstance(core, MultiPolygon) else [core]
        polys = [q for q in polys if q.area > 0.05]
        verts, faces, vnorms, rings_all = [], [], [], []
        for poly in polys:
            v2, f2, n2, rg = mesh_polygon(orient(poly, 1.0), r, h)
            off = len(verts)
            verts.extend(v2)
            vnorms.extend(n2)
            faces.extend([[a + off, b + off, c + off] for a, b, c in f2])
            rings_all.extend(rg)
        vol = signed_volume(verts, faces)
        assert vol > 0, "P%d 绕序错误 vol=%.1f" % (idx, vol)
        big = max(polys, key=lambda q: q.area)
        rp = big.representative_point()
        lo = [min(v[k] for v in verts) for k in range(3)]
        hi = [max(v[k] for v in verts) for k in range(3)]
        old = p["bbox_size"]
        p["verts"] = verts
        p["faces"] = faces
        p["vnormals"] = vnorms
        p["rings"] = [[[round(x, 5), round(y, 5)] for x, y in rg] for rg in rings_all]
        p["rim_r"] = round(r, 4)
        p["core_half"] = round(h - r, 4)
        p["stand"] = [round(rp.x, 5), round(rp.y, 5), round(h, 5)]
        p["bbox_size"] = [round(hi[k] - lo[k], 4) for k in range(3)]
        total += len(faces)
        print("P%-2d h=%.2f r=%.2f 覆盖=%.0f%% 块=%d 环=%d verts=%d faces=%d bbox %s→%s" % (
            idx, h, r, cover * 100, len(polys), len(rings_all), len(verts), len(faces),
            ["%.0f" % x for x in old], ["%.0f" % x for x in p["bbox_size"]]))
    d["meta"]["rounded"] = ("13.0 圆缘板:实体=(核心区×[±(h−r)])⊕球(r);r 逐件自适应"
                            "(细带血泪:叶片是 ~4.6m 宽弯带,计划 rim=3.5 内缩会消失);"
                            "销孔=内圈圆缘;凸台细节被圆板取代")
    json.dump(d, open(DST, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    print("== 写出 %s(总面数 %d) ==" % (os.path.abspath(DST), total))


if __name__ == "__main__":
    main()
