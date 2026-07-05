# 重力竞速 — 手感验证 Demo(P0+P1)

对应《Demo计划_手感验证》。灰盒游乐场:平地、两个内折角(R1.5 / R3.0)、
2m 台阶(R0.75 小弧)、10m 沟壑、四周开放边缘、六向循环空间 + 副本渲染。

## 怎么玩
Godot 打开本项目直接 F5。**W/S** 油门/刹车倒车,**A/D** 转向,**R** 复位。
HUD 显示:速度、当前重力方向、离面秒数(坠落计时器)、上次坠落时长、回环次数。

## 参数在哪调(§5 参数日志表 → Inspector)
| 参数 | 位置 | 说明 |
|---|---|---|
| 重力强度 g | Ball → `g_strength` (25) | 越大越"扎实" |
| 坠落加速系数 | Ball → `fall_accel_coeff` (1=关) | 空窗太长再开 |
| 空中操控 | Ball → `air_control` (0.85) | 相对地面 |
| 油门/刹车/转向/抓地 | Ball → 驱动组 | 实效加速≈标称×0.75(摩擦分流去转动) |
| 相机旋转速度 | CameraRig → `rot_speed_deg` (225=90°/0.4s) | **P0 最关键参数** |
| 相机旋转曲线 | CameraRig → `rot_curve` | EaseInOut/Linear/EaseOut 三选 |
| 过渡弧半径 | Geometry/Fillet* → `radius` | 改了立即重建 |
| 世界单元边距 | WorldWrap → `unit_margin` | 垂直分量=坠落空窗主旋钮;**水平分量必须 <1m(球直径),否则副本间缝隙会形成无限坠落柱** |

改几何直接在编辑器里动 `Geometry` 下的 CSG 节点即可。
`tools/build_playground.gd` 是场景初始生成器,**重跑会覆盖手改的几何**,一般不用再碰。

## 自动化验证(改完机制脚本后跑)
```sh
<Godot> --headless --path . -s test/headless_sim.gd   # 无头冒烟:翻面/掉落/回环量化断言
<Godot> --path . -s test/_livecheck.gd                 # 有头录帧到 /tmp/lc_frames(视觉验收用)
```
⚠️ 验证物理必须 `Engine.time_scale = 1`:实测 time_scale>1 时力被放大(≈×1.4),数据不可用。

## 机制实现要点(scripts/ball.gd)
- 自定义重力:`gravity_scale=0`,每步 `apply_central_force`;接触法线优先、贴面射线兜底;离面冻结重力方向(3.1-B)。
- 凸棱=飞出(3.1-B,v0.4 删除"贴棱卷过"):判据是**法线偏转方向**——凹角/弧上法线背着行进方向转(Δn·v<0)照常接住;凸棱上法线朝行进方向倒(Δn·v>0)不接管重力,球弹道飞出。不能用 n·v 判(绕棱转动时恒为负)。
- 翻面无损(3.1-A):贴面期间重力每转一步,速度矢量跟着转;解算器去穿透冲量吃掉的切向速度按上一步的量恢复,被整段杀光时沿航向重建。能量上界=上一步速度。
- 回环:球出世界单元即瞬移回绕(`_integrate_forces` 内),相机收 `wrapped` 信号同步平移+重置物理插值,零跳变;副本=26 邻域全铺(对角方向也无缝)、去碰撞、调暗。
- 球摩擦刻意低(0.25):驱动/刹车/抓地全是显式力,高摩擦会在过弧的大法向力下狠拖切向速度。

## 已知工程坑(改代码前必读)
- **CSGPolygon3D MODE_DEPTH 沿本地 −Z 挤出**(烘焙顶点 z∈[−depth,0])。过渡弧的摆放(build_playground `_fillet`)与解析包围盒(world_wrap `_merged_aabb`)都按此约定配对,改任何一处极性必须两处同改。
- **验证物理必须 `Engine.time_scale=1`**:>1 时力被放大(≈×1.4),且 `physics_frame` 信号每渲染帧只发一次;计时用 `Engine.get_physics_frames()`。
- **CSG 碰撞体是空心背面剔除网格**:探针完全嵌进内部时 `intersect_shape` 返回 0 命中——检测"相机是否穿几何"要用球→相机的 `intersect_ray`,不能用以相机为中心的重叠查询。
