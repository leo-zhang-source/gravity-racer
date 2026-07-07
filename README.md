# 重力竞速 — 手感验证 Demo(P0+P1)

对应《Demo计划_手感验证》。灰盒游乐场:平地、两个内折角(R1.5 / R3.0)、
2m 台阶(R0.75 小弧)、10m 沟壑、四周开放边缘、六向循环空间 + 副本渲染。

## 怎么玩(操控:鼠标视角 + WASD 相对移动)
Godot 打开本项目直接 F5。**鼠标**自由控视角(第三人称轨道相机),**WASD** 朝相机的前后左右移动,
**按与运动反向的键即减速**,**R** 复位,**ESC** 释放鼠标(点击窗口重新捕获)。
移动是"相对相机"的:视角转了,WASD 的方向跟着转。重力翻面时相机 up 平滑跟随(防眩晕)。
HUD 显示:速度、当前重力方向、离面秒数(坠落计时器)、上次坠落时长、回环次数、当前世界单元。

## 参数在哪调(§5 参数日志表 → Inspector)
| 参数 | 位置 | 说明 |
|---|---|---|
| 重力强度 g | Ball → `g_strength` (25) | 越大越"扎实" |
| 坠落加速系数 | Ball → `fall_accel_coeff` (1=关) | 空窗太长再开 |
| 空中操控 | Ball → `air_control` (0.85) | 相对地面 |
| 移动加速/上限 | Ball → `accel` (30) / `max_speed` (22) | 朝相机方向 |
| 反向制动 | Ball → `brake_strength` (1.6) | 按反向键的额外减速利落度 |
| 转向跟脚 | Ball → `turn_grip` (6) | 大=跟脚,0=纯漂移 |
| 无输入阻尼 | Ball → `ground_damp` (1) | 0=纯惯性只靠反向键停 |
| 鼠标灵敏度 | CameraRig → `mouse_sensitivity` (0.22) | °/px;`invert_y` 反转俯仰 |
| 相机距离/俯仰 | CameraRig → `distance`(7)/`default_pitch_deg`(18) | 俯仰范围 `pitch_min_deg`(−20)/`pitch_max_deg`(78) |
| 臂长下限/贴地净高 | CameraRig → `min_arm`(2.5)/`ground_clearance`(0.5) | 防拉近塌缩、防相机钻地板(T2) |
| up 追重力速度 | CameraRig → `up_rot_speed_deg` (225) | **翻面防眩晕核心参数** |
| 过渡弧半径 | Geometry/Fillet* → `radius` | 改了立即重建 |
| **跨单元坠落时长** | WorldWrap → `target_fall_time` (3.2s) | 反推垂直间距;3.0–4.0 是纵深验收带 |
| 水平间距 | WorldWrap → `unit_margin.x/z` (20/18) | 环顾/坠落时四周世界的"远处感" |
| 竖直副本层数 | WorldWrap → `copy_layers_v` (2) | 坠落纵深;水平层 `copy_layers_h` (1) |
| 空柱救援触发 | Ball → `rescue_after` (7s) | AFK 久坠才兜底;`rescue_accel_frac` (0.1) 漂移力 |
| 射线维持角 | Ball → `max_stick_angle` (30°) | 悬棱探到侧面>此角不接管 |

改几何直接在编辑器里动 `Geometry` 下的 CSG 节点即可。
`tools/build_playground.gd` 是场景初始生成器,**重跑会覆盖手改的几何**,一般不用再碰。

## 自动化验证(改完机制脚本后跑)
```sh
<Godot> --headless --path . -s test/headless_sim.gd    # 无头冒烟:翻面/掉落/回环/救援量化断言(39项)
<Godot> --headless --path . -s test/test_controls.gd   # 无头:新操控(WASD相对移动/反向减速/转视角)
<Godot> --path . -s test/_livecheck_controls.gd        # 有头录帧:操控+相机视觉验收(交 codex)
```
⚠️ 验证物理必须 `Engine.time_scale = 1`:实测 time_scale>1 时力被放大(≈×1.4),数据不可用。
⚠️ 无头测试走 `ball.autopilot=true`(沿 heading 驱动,绕开相机);手动路径(相机相对移动)靠 test_controls 覆盖。

## 机制实现要点(scripts/ball.gd)
- 自定义重力:`gravity_scale=0`,每步 `apply_central_force`;接触法线优先、贴面射线兜底;离面冻结重力方向(3.1-B)。
- **凸棱=飞出(3.1-B),判据 = 接触法线在"稳定基准 `_ref_up` 的水平行进方向"上的投影 `lean`**:凸棱法线朝行进方向倒(lean>0)⇒ 飞出;凹角/撞墙法线迎面(lean<0)⇒ 接管;平地≈0。⚠️ 基准**不能**从 gravity_dir 派生(卷棱时 up/heading 全被同步污染,lean 恒≈0,慢速必卷);`_ref_up` 靠"历史锥"锚定——法线最近 8 帧停在 2° 锥内才吸附,漂移期间冻结在进入前的面。门用 `_prev_had_contact`(非 grounded),否则凸棱飞出那帧转 airborne 后下一帧被迫接管、每隔帧卷一步。瞬移/复位必须 `clear_surface_state()` 清残留基准。
- 翻面无损(3.1-A):贴面期间重力每转一步,速度矢量跟着转;解算器去穿透冲量吃掉的切向速度按上一步的量恢复,被整段杀光时沿航向重建。能量上界=上一步速度。
- 回环:球出世界单元即瞬移回绕,相机收 `wrapped` 信号同步平移+重置物理插值,零跳变。
- **副本(Manifold Garden 式无限纵深,修复计划4.0,codex 判达标)**:①**性能地基**——`CSGShape3D.bake_static_mesh()` 把场地 8 个 CSG 烘焙合并成 1 份带顶点色的 ArrayMesh,44 份副本全是共享该 mesh 的 `MeshInstance3D`(GPU 实例化,不再 `duplicate()` 整棵 CSG 树,加层不爆,稳 60fps)。CSG 烘焙需几帧求值,故副本生成 await 8 帧(wrap 注入不依赖它、已先做)。②**层数**——第1层 26 邻域 + 竖直第2层含 3×3 斜邻格(坠落斜视角不空)。③**消除"地图闪现"的关键是副本与本体逐面同色**(烘焙顶点色=各 CSG 的 albedo):瞬移把球从本体旁送到副本旁,地面颜色**连续不跳变**——副本用单色(≠本体)会让瞬移瞬间地面亮度跳变穿帮(codex 发现的"白色平台突现",走过的弯路)。④纵深靠**地板压暗(~0.5)+ 亮雾(0.68)**:近处地面暗、清晰、对比背景,远处被亮雾推回背景色而融入(`fog_density` 0.006 + `fog_aerial_perspective`)。远景灰化强度是 T4 观感微调项。
- **空柱救援**:水平间距>球径后,场地水平范围外的缝隙成竖直贯通空柱。离面超 `rescue_after` 且**无任何输入**时,向场地中心极慢漂移兜底;任意输入立即取消,绝不夺操控。
- 球摩擦刻意低(0.25):驱动/刹车/抓地全是显式力,高摩擦会在过弧的大法向力下狠拖切向速度。

## 相机(scripts/camera_rig.gd,鼠标轨道相机 v3)
- **屏幕右 = `_fwd.cross(_up)`**(= 相机 basis.x);写反成 `_up.cross(_fwd)` 会让 A/D 镜像(球朝屏幕左)。改方向 bug 禁止"再乘 −1"对冲,查根源。
- **遮挡顺序必须"先贴地滑行、再视线扫掠"**:先把理想机位沿 up 抬到"行驶面+净高"之上(抬头看时不钻地板),再沿焦点→机位视线扫掠遮挡。反了(先扫掠)会把脚下地面当遮挡压短臂长→拉近/塌缩(卡死)。扫掠带 `min_arm` 下限、`exclude` 球自身 RID。
- **WASD 方向:相机屏幕系合成 → 平行输运到球切平面**。ball 用 `Quaternion(cam_up, -gravity_dir) * (cam_fwd*W + cam_right*D)` 投影。过渡期(球 up 翻面已跳、相机 up 以 `up_rot_speed_deg` 慢追)靠这个旋转消除双坐标系分歧,按住 W 球向随画面连续转、不"抢方向盘"。
- 正对墙撞面翻转后新 up 与前向量共线→正交化归零,用球运动方向兜底重建前向量防崩溃。

## 设计已决(T2 拉大垂直单元 103m 的副作用)
- **沟壑坠落 = 3.1s(已接受,2026-07-06)**:沟壑本质是穿垂直单元的洞,单元拉大后掉进沟壑=跨单元坠落=3.1s。设计定调:沟壑等同"掉出边缘"的跨单元坠落,纵深一致,靠空中操控瞄落点——不再是短"电梯"。修订了《修复计划》"沟壑短掉落不受影响"的表述。
- **顶棱水平飞出坠落 7.8s(原型阶段观察,不处理)**:爬到墙顶从凸棱水平飞出后球水平飘、穿多次回环才落。有空中操控+救援兜底不会卡死;是否真难受留待实玩确认,暂不优化。

## 已知工程坑(改代码前必读)
- **CSGPolygon3D MODE_DEPTH 沿本地 −Z 挤出**(烘焙顶点 z∈[−depth,0])。过渡弧的摆放(build_playground `_fillet`)与解析包围盒(world_wrap `_merged_aabb`)都按此约定配对,改任何一处极性必须两处同改。
- **验证物理必须 `Engine.time_scale=1`**:>1 时力被放大(≈×1.4),且 `physics_frame` 信号每渲染帧只发一次;计时用 `Engine.get_physics_frames()`。
- **CSG 碰撞体是空心背面剔除网格**:探针完全嵌进内部时 `intersect_shape` 返回 0 命中——检测"相机是否穿几何"要用球→相机的 `intersect_ray`,不能用以相机为中心的重叠查询。
