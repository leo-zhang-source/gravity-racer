#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""改进计划11.0:FK 黄金值生成器——按源 render.js/物理引擎的 FK 语义(setPose/setTilt)
逐帧复刻运动学行波,产出 test/fixtures/skeleton_fk_golden.json 供 GDScript 驱动器对照。

同时计算:P1 出生点(静止位形 + 地图参数 t=0 两套)、两组参数的叶尖峰值线速度(任务4 数据)。

FK 语义(与源一字对齐):
  headQuat = Rz(-tilt) ⊗ Rx(roll)
  head.pos = clampWorld + [0,bob,0] - headQuat·clampLocal,  clampLocal = clampWorld - com0
  逐铰 k:  pa = posA + qA·ra_k ;  qB = qA ⊗ RotY(θ_k) ;  posB = pa - qB·rb_k
    ra_k = anchor_k - com_parent, rb_k = anchor_k - com_child(全局静止位形差,常量)
  θ_k(t) = base_k + amp·sin(2πf·t - dphase·k),  bob(t) = bob_amp·sin(2πf·t)
用法: python3 tools/skeleton_fk_golden.py
"""
import json
import math
import os

HERE = os.path.dirname(__file__)
DATA = os.path.join(HERE, "..", "assets", "skeleton", "skeleton_data.json")
OUT = os.path.join(HERE, "..", "test", "fixtures", "skeleton_fk_golden.json")

BALL_R = 0.5
SPAWN_CLEARANCE = 0.15


def qaxis(ax, ang):
    s = math.sin(ang / 2)
    return [ax[0] * s, ax[1] * s, ax[2] * s, math.cos(ang / 2)]


def qmul(a, b):
    return [a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
            a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
            a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
            a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]]


def qrot(q, v):
    qx, qy, qz, qw = q
    ix = qw * v[0] + qy * v[2] - qz * v[1]
    iy = qw * v[1] + qz * v[0] - qx * v[2]
    iz = qw * v[2] + qx * v[1] - qy * v[0]
    iw = -qx * v[0] - qy * v[1] - qz * v[2]
    return [ix * qw + iw * -qx + iy * -qz - iz * -qy,
            iy * qw + iw * -qy + iz * -qx - ix * -qz,
            iz * qw + iw * -qz + ix * -qy - iy * -qx]


def add(a, b):
    return [a[0] + b[0], a[1] + b[1], a[2] + b[2]]


def sub(a, b):
    return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]


class Skeleton:
    def __init__(self, data):
        self.parts = data["parts"]
        self.joints = data["joints"]
        w = data["wave"]
        self.base = w["base"]
        self.clamp_world = w["clamp_world"]
        self.clamp_local = sub(self.clamp_world, self.parts[0]["com"])
        self.ra = [sub(j["anchor"], self.parts[j["parent"]]["com"]) for j in self.joints]
        self.rb = [sub(j["anchor"], self.parts[j["child"]]["com"]) for j in self.joints]

    def pose(self, t, amp_deg, freq_hz, dphase, bob_m, tilt_deg, roll_deg, wave_on=True):
        amp = math.radians(amp_deg)
        w = 2 * math.pi * freq_hz
        bob = bob_m * math.sin(w * t) if wave_on else 0.0
        qh = qmul(qaxis([0, 0, 1], -math.radians(tilt_deg)),
                  qaxis([1, 0, 0], math.radians(roll_deg)))
        pos0 = sub(add(self.clamp_world, [0, bob, 0]), qrot(qh, self.clamp_local))
        out = [(pos0, qh)]
        for k in range(len(self.joints)):
            theta = self.base[k] + (amp * math.sin(w * t - dphase * k) if wave_on else 0.0)
            pa_pos, pa_q = out[self.joints[k]["parent"]]
            pa = add(pa_pos, qrot(pa_q, self.ra[k]))
            qb = qmul(pa_q, qaxis([0, 1, 0], theta))
            out.append((sub(pa, qrot(qb, self.rb[k])), qb))
        return out


def tip_speed(skel, params, n_samples=1440):
    """一个周期内全件极端顶点的最大线速度(数值微分 h=1e-3s)。"""
    period = 1.0 / params["freq_hz"]
    # 每件取 |v| 最大的 40 个顶点作候选(叶尖必在其中)
    cand = []
    for i, p in enumerate(skel.parts):
        vs = sorted(p["verts"], key=lambda v: -(v[0] ** 2 + v[1] ** 2 + v[2] ** 2))[:40]
        cand.append(vs)
    h = 1e-3
    best = (0.0, -1, 0.0, [0, 0, 0])  # speed, part, t, 顶点局部坐标
    for s in range(n_samples):
        t = period * s / n_samples
        pose_a = skel.pose(t - h, **params)
        pose_b = skel.pose(t + h, **params)
        for i in range(len(skel.parts)):
            (posa, qa), (posb, qb) = pose_a[i], pose_b[i]
            for v in cand[i]:
                wa = add(posa, qrot(qa, v))
                wb = add(posb, qrot(qb, v))
                sp = math.dist(wa, wb) / (2 * h)
                if sp > best[0]:
                    best = (sp, i, t, v)
    return best


def spawn_on_p1(skel, pose):
    """P1 顶面出生点:材料内站点(stand,顶面最大三角形质心)沿"世界 Y 分量为正"的
    厚度法线抬 球半径+余量。⚠️ 不能用 com 列——月牙叶质心在材料空洞上方。"""
    pos, q = pose[1]
    n = qrot(q, [0, 0, 1])   # 局部厚度轴 = 场景 Z(见 extract_skeleton.py 轴向注)
    stand = list(skel.parts[1]["stand"])   # 局部 (x,y,+3.5)
    if n[1] < 0:
        n = [-n[0], -n[1], -n[2]]
        stand[2] = -stand[2]               # 等厚挤出体:±Z 面足印相同
    surf = add(pos, qrot(q, stand))
    sp = add(surf, [n[0] * (BALL_R + SPAWN_CLEARANCE),
                    n[1] * (BALL_R + SPAWN_CLEARANCE),
                    n[2] * (BALL_R + SPAWN_CLEARANCE)])
    return sp, n


def main():
    data = json.load(open(DATA, encoding="utf-8"))
    skel = Skeleton(data)
    w = data["wave"]

    original = dict(amp_deg=w["amp_deg"], freq_hz=w["freq_hz"], dphase=w["dphase"],
                    bob_m=w["bob_m"], tilt_deg=w["tilt_deg"], roll_deg=w["roll_deg"])
    # 任务4 起步定值:f×0.10(=0.038Hz)。计划建议的 f×0.25 实测叶尖 24.5 m/s 超限
    # (计划的 33→8 估算只算了单铰 ω×r,漏了全链累积杠杆 + bob 平动分量);
    # f×0.10 保 amp/bob 原值(波形空间形状不变,只放慢节奏)→ 9.79 m/s ≤ 10。
    map_scale = dict(original)
    map_scale["freq_hz"] = round(w["freq_hz"] * 0.10, 6)

    def dump_samples(params, times, wave_on=True):
        out = []
        for t in times:
            bodies = skel.pose(t, wave_on=wave_on, **params)
            out.append({"t": t, "bodies": [{"pos": [round(c, 6) for c in p],
                                            "quat": [round(c, 9) for c in q]}
                                           for p, q in bodies]})
        return out

    static_pose = skel.pose(0.0, wave_on=False, **original)
    spawn_static, n_static = spawn_on_p1(skel, static_pose)
    map_t0 = skel.pose(0.0, wave_on=True, **map_scale)
    spawn_map, n_map = spawn_on_p1(skel, map_t0)

    print("== 叶尖峰值线速度(数值实测,含 bob 分量) ==")
    sp_o = tip_speed(skel, original)
    sp_m = tip_speed(skel, map_scale)
    print("  原观感  amp=8° f=%.3fHz bob=%.1fm → %.2f m/s @P%d t=%.2fs" % (
        original["freq_hz"], original["bob_m"], sp_o[0], sp_o[1], sp_o[2]))
    print("  地图起步 amp=8° f=%.4fHz bob=%.1fm → %.2f m/s @P%d t=%.2fs" % (
        map_scale["freq_hz"], map_scale["bob_m"], sp_m[0], sp_m[1], sp_m[2]))

    fixture = {
        "params_original": original,
        "params_map": map_scale,
        # vertex=峰速顶点局部坐标——测试须追踪它本身;"按质心距最远的顶点"不是峰速点
        # (实测真峰速在 P3 按质心距排第 6 的顶点上,最远点低估 ~2.7%,评审确认项)
        "tip_speed_original": {"speed": round(sp_o[0], 3), "part": sp_o[1], "vertex": sp_o[3]},
        "tip_speed_map": {"speed": round(sp_m[0], 3), "part": sp_m[1], "vertex": sp_m[3]},
        # 采样时刻须帧对齐(N/60):sync_to_physics 体在物理帧外写 transform 不生效,
        # 测试只能"驱动 N 帧后在循环内读",故黄金值也取整帧时刻
        "static": dump_samples(original, [0.0], wave_on=False),
        "wave_original": dump_samples(original, [0.7, 1.95, 3.05]),
        "theta0_original_t600": [
            skel.base[k] + math.radians(original["amp_deg"])
            * math.sin(2 * math.pi * original["freq_hz"] * 600.0 - original["dphase"] * k)
            for k in range(10)],
        "spawn_static": {"pos": [round(c, 5) for c in spawn_static],
                         "normal": [round(c, 6) for c in n_static]},
        "spawn_map_t0": {"pos": [round(c, 5) for c in spawn_map],
                         "normal": [round(c, 6) for c in n_map]},
        "ball_radius": BALL_R,
    }
    os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
    json.dump(fixture, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    print("== 写出 %s ==" % os.path.abspath(OUT))
    print("  静止位形 P1 顶面法线 %s(世界系)" % (["%.3f" % c for c in n_static]))
    print("  出生点(静止) %s / (地图t=0) %s" % (
        ["%.2f" % c for c in spawn_static], ["%.2f" % c for c in spawn_map]))
    for i, (p, q) in enumerate(static_pose):
        print("  P%-2d pos=(%8.3f,%8.3f,%8.3f)" % (i, p[0], p[1], p[2]))


if __name__ == "__main__":
    main()
