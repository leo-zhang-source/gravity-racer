extends RigidBody3D
## 手感验证 Demo——球体控制器(《Demo计划_手感验证》§3)
## 核心规则:撞上的面接住你(接触法线→重力),离开的面不会(离面时重力方向冻结)。
## 所有 @export 即 §5 参数日志表里的旋钮,在 Inspector 的 Ball 节点上调。

signal wrapped(offset: Vector3)   # 回环瞬移时发出(相机同步位移用)

@export_group("重力")
@export var g_strength := 25.0            ## 重力强度 m/s²
@export var fall_accel_coeff := 1.0       ## 坠落加速系数(1=关;>1 离面时重力按此倍率增强)
@export var max_stick_angle := 30.0       ## 贴面射线维持的最大角度°(超过=大角度跳变,不接管;防悬棱卷面)
@export var terminal_speed := 90.0        ## 坠落速度上限(13.0 倒挂清理:45→90 保持"坠落比冲刺快";⚠软钳制,平衡点≈终速+g/2,实测旧值 45 实为 ~57)

@export_group("磁吸(修复计划8.0·设计变更1)")
## 磁吸是"力",不是重力方向来源——面检测/凸棱判据/重力切换一律不动(计划规则0)。
## A段·接触吸附:被面接住(grounded 且有真实接触)时沿−面法线恒定吸附。不写挣脱判定——
## 凸弧上向心需求 v²/r 超过(重力分量+吸附)时物理自然离面,即"动能冲破吸附";
## 凸棱不接管帧 grounded=false 自动断吸(接触断=吸附断,直角凸棱维持现状,低速贴棱翻过=变更4)。
## ⚠ A 不是体感旋钮:平地被 μ 补偿刻意抹平、本场地无凸弧,玩家可感的"吸力"全在 B 段。
## 实测 A=20(0.8×g 上限)反而放大入弧首帧解算器弹开(离地 2→4 帧),无收益——维持 0.5×g。
@export var mag_contact_accel := 25.0     ## A段吸附加速度 m/s²(13.0 贴稳层:1×g;⚠改此值须同步重算 μ=0.25×g/(g+A),现 0.125)
## B段·近场吸附:未接触但沿当前重力方向 mag_field_range 内探测到"重力同侧"可行驶面时,
## 朝面吸力、随面距线性衰减到 0。只吸重力同侧的面(过棱不被侧面抓走——全向吸是变更4)。
## 2026-07-08 体感调参:起调值(7.5/0.75m)玩家几乎无感(球面外仅 0.25m、力 0.3g)——
## 8.0 增强到 0.8×g/3m;9.0 全向调参再上调 40/10m 并沿用为权威默认(10.0 甩出点 R4 按
## "现默认 40/10"复核:分速豁免门保住高速甩出,强场与甩出点兼得,默认不动、拍板归 xizhe)。
@export var mag_field_accel := 100.0       ## B段近场吸力峰值 m/s²(13.0 闸门定值:2.2×g;×10 图实测闸门中心 68=0.85×max;起调 120 会在 ×10 消灭闸门)
@export var mag_field_range := 30.0        ## B段作用距离(米,从球心;13.0 闸门定值 12)
## 贴面维持射线长度(米,从球心):微腾空时跟踪面法线防重力抖动,专用短探——
## ⚠️ 与 B段射程解耦!共用长射程会让"驶下台阶"被 2m 下方的地板隔空判成贴地(grounded 失真)。
@export var stick_reach := 0.75

@export_group("磁吸·全向(改进计划9.0·变更1扩展)")
## 全向隔空吸附:真离面(无接触且非维持)时,星型 15 向(重力向+6轴+8对角)近场探测,
## 取"最近可行驶面"为唯一目标(不做多面合力——走廊里合力会悬停打架),朝面施吸力:
##   目标=重力向(脚下)→ 全额 mag_field_accel(8.0 手感不动);
##   目标=侧向 → ×mag_omni_side_scale,有移动输入再 ×mag_omni_input_scale(吸力让位操控)。
## 贴面行驶时全向不生效(A段+沿重力B段维持现状)——否则沿墙开车被侧拽,驾驶毁。
## 凸棱飞出后冻结窗内目标限"重力同侧"(3.1-B"凸棱=干脆飞出"铁律不破);窗后全向放开——
## 从墙旁坠落会被吸回贴上,即 9.0 目标体验。13.0:窗从按时间改按离面距离——
## 0.3s 在 80m/s 下=24m 免疫走廊(低速 0.3s 又只有几十厘米),距离制对全速度域一致。
## ⚠ 0.5 是 9.0 定值(README/_verify_omni 同口径)。曾遗留实验值 3.0(=4.8×g 侧拉):台阶慢速
## 跌落在冻结窗到期一瞬被拽回台侧壁、落不到正下方地面(headless_sim 场景5b 实测复现)——
## "低风险飞出教学"的原语被吸墙吃掉。侧向吸的验收口径见 _verify_omni T2(0.5 下 10/10 吸上墙)。
@export var mag_omni_side_scale := 0.5      ## 侧向吸力占比(×mag_field_accel;0=退回纯脚下吸;"被拽感"过强按 0.5→0.35→0.25 调)
@export var mag_omni_hysteresis := 1.2      ## 目标切换滞回:新目标须比现目标近此倍数(防走廊抖吸)
@export var mag_omni_input_scale := 0.7  ## 有移动输入时侧向吸力再乘(让位操控)
@export var mag_freeze_dist := 1.0          ## 凸棱飞出后的全向冻结距离 m(13.0;起调 3m 会在低速+薄几何上"窗大于几何"——0.5m/s 越 2m 厚墙顶,3m 免疫直接飞越墙体,9.0 顶面吸回不可达;1m 足够离棱区,80m/s 下免疫 0.0125s 仍远优于旧 0.3s=24m 走廊;时间参数退役)

@export_group("移动基·极点回退(改进计划12.0·任务4)")
## 视线投影模长 < lo → 全用屏幕上投影;> hi → 全用视线投影;之间线性混合(同向侧)
## 或滞回硬选(对峙侧)。过渡带抖动 → 拉开两值;阈值语义中心 ≈0.25。
@export var pole_blend_lo := 0.15         ## 极点回退混合带下界(视线切平面投影模长)
@export var pole_blend_hi := 0.35         ## 极点回退混合带上界

@export_group("空中操控面(改进计划14.0·方案甲)")
## 取证(任务1)定罪:空中重力冻结在歪叶法线上,操控面 ⊥冻结重力 → W 直接产生世界竖直
## 推力(实测峰值 55 m/s²,>2 定罪线)+ 画面前与实际走向水平错开 8~24°。
## 方案甲(竞速惯例:空中以屏幕为准):空中操控面改 ⊥相机屏幕上(cam_up)——所见即所按;
## 贴面维持 ⊥重力(现状)。两态经 move_base_blend_time 基混合过渡(落面不跳向)。
@export var move_base_blend_time := 0.2   ## 空中↔面基切换的混合时长 s(指数趋近,此时长内基本完成)
## 14.0 任务3 红灯桩:人为注入歪斜移动基(绕屏幕右轴旋转此弧度)。仅供断言自证能抓歪斜,
## 游戏内恒 0=零影响。
var debug_skew_move := 0.0

@export_group("驱动(鼠标视角 + WASD 相对移动)")
@export var accel :=80.0                 ## 移动加速度 m/s²(朝相机方向)
@export var max_speed := 60.0             ## 速度软上限 m/s
@export var brake_strength := 1.6         ## 反向制动倍率:按与运动反向的键额外减速(1=仅自然反向力)
@export var turn_grip := 6.0              ## 转向跟脚:衰减垂直移动方向的侧滑 /s(大=跟脚,0=纯漂移)
@export var ground_damp := 1.5           ## 无输入地面滑行阻尼 /s(0=纯惯性,只靠反向键停)
@export var air_control := 0.85           ## 空中操控系数(相对地面,计划书已定 0.85)

@export_group("空柱救援")
## 水平间距拉大后,副本间出现竖直贯通空柱,球在柱中会无限坠落(T4)。
## 玩家有空中操控可自救;救援只兜 AFK 的底:无输入且久坠时,向场地中心极慢漂移。
@export var rescue_after := 7.0           ## 触发:离面超此秒数(应 >跨单元坠落时长,约 2×)
@export var rescue_accel_frac := 0.1      ## 救援漂移加速度 = 地面驱动 accel × 此比例(极小)

@export_group("初始")
@export var heading := Vector3.FORWARD    ## 初始航向(运行时=当前航向,切于行驶面)

# ―― 运行时状态(HUD / 相机 / 测试读取,勿手改) ――
var gravity_dir := Vector3.DOWN   # 当前"下"。只被环境改变:接触面法线或落面,玩家不能主动切
var grounded := false
var airborne_time := 0.0          # 当前离面秒数
var last_fall_time := 0.0         # 上一次坠落总时长
var wrap_count := 0
var speed := 0.0                  # 显示用速度(地面取切向,空中取全速)

# 回环单元(WorldWrap 在 ready 后注入;INF = 该轴不回绕)
var wrap_center := Vector3.ZERO
var wrap_half := Vector3(INF, INF, INF)
var rescue_center := Vector3.ZERO   # 空柱救援漂移目标(=场地中心,WorldWrap 注入)
var rescue_active := false          # 本帧是否施加了救援力(HUD/测试可读)
var mag_contact_on := false         # 本帧 A段接触吸附是否施力(HUD/测试可读)
var mag_field_dist := -1.0          # 本帧 B段作用面距(球面→面,米;<0=未作用)(HUD/测试可读)
var stick_fallback_count := 0       # 贴面射线"维持"兜底触发计数(8.0任务1验收:高速过弧应为0;测试清零后读)
# ―― 全向磁吸(9.0)运行时(HUD/测试可读) ――
# ―― 施力记账分通道(改进计划14.0·任务1取证/任务3断言;单位 m/s²,每物理步重写)――
# 每处 apply_central_force 同步把"加速度贡献"记进对应通道,取证/断言按通道归因,
# 不再从总加速度里反推(B场分量混入输入通道的误报,计划任务3"不过怎么办"预判的坑)。
var acc_gravity := Vector3.ZERO   # 重力通道(含坠落增强)
var acc_mag := Vector3.ZERO       # 磁吸通道(A段接触+贴面B段+全向近场)
var acc_input := Vector3.ZERO     # 输入通道(驱动/制动/转向跟脚——纯玩家 WASD 产物)
var acc_damp := Vector3.ZERO      # 阻尼通道(无输入地面阻尼+终速软钳)
var acc_rescue := Vector3.ZERO    # 空柱救援通道
var move_dir_out := Vector3.ZERO  # 本帧移动基输出(单位向量;ZERO=无输入;取证用)
var mag_probe_dir := Vector3.ZERO   # 星型最近"侧向"候选方向(纯探测,不代表施力;ZERO=无)
var mag_probe_dist := -1.0          # 上述候选面距(球面→面,米;<0=无)
var mag_target_dir := Vector3.ZERO  # 本帧全向施力目标方向(ZERO=未施力)
var mag_target_dist := -1.0         # 本帧全向施力目标面距
var mag_target_side := false        # 本帧施力目标是否侧向(非脚下)
var omni_probe_enabled := true      # 星型探测开关(性能对比测试用)
var _star_hits: Array = []          # 本帧星型命中:[idx, dir, dist球心, normal]
var _omni_idx := -1                 # 滞回:当前全向目标的射线索引(-1=无)
var _freeze_active := false         # 凸棱飞出冻结窗(13.0 距离制+时间上限双门)
var _freeze_origin := Vector3.ZERO  # 飞出点(距离制原点)
var _freeze_air_t := 0.0            # 窗内空中累计时长(枢转期 has_contact 不计,续 9.0 教训)
var _star_q: PhysicsRayQueryParameters3D   # 星型射线复用查询(逐帧 new ×10 是帧耗大头)
var _probe_tick := 0                # 星型降频计数(贴地时每6步一测=纯HUD刷新,离面每帧=施力保真)
var probe_usec_acc := 0             # 星型探测累计耗时 µs(T1c 性能验收直读,免帧计时底噪)

# 星型 10 向(6 轴 + 4 水平对角);重力向由贴面射线兼任(候选 0 号),合计 11 向。
# 14向(含8立方对角)实测帧耗超验收(+1.95ms>0.3),按计划"不过怎么办"降 10 向:
# 水平对角是抓墙主力,立体对角的职责由 6 轴+脚下射线覆盖,损失最小。
const STAR_DIRS: Array[Vector3] = [
	Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0),
	Vector3(0, -1, 0), Vector3(0, 0, 1), Vector3(0, 0, -1),
	Vector3(0.7071068, 0, 0.7071068), Vector3(-0.7071068, 0, 0.7071068),
	Vector3(0.7071068, 0, -0.7071068), Vector3(-0.7071068, 0, -0.7071068),
]

# 移动基向量(相机每帧注入:相机屏幕前方/右方/上方,世界坐标)。球据此在切平面驱动。
var cam_fwd := Vector3.FORWARD
var cam_right := Vector3.RIGHT
var cam_up := Vector3.UP

# 无头测试用自动驾驶:沿 heading 驱动(auto_throttle 前后、auto_steer 转 heading),绕开相机
var autopilot := false
var auto_throttle := 0.0
var auto_steer := 0.0
var _last_move_dir := Vector3.FORWARD   # 最近一次非零移动方向(速度输运兜底/相机初值)
var _pole_move := false           # 12.0 任务4:极点回退模式滞回锁存(对峙侧防抖切)
var _move_up := Vector3.UP        # 14.0 方案甲:操控面法线的混合状态(面基↔屏幕基平滑切换)
var _land_blend_left := 0.0       # 14.0:落面基混合过渡窗剩余秒数(仅落面后 0.2s 内混合)
var trace_enabled := false
var trace: Array = []
var diag_contacts := false        # T1 诊断:逐步记录原始接触法线+冲量(拿数据用,不改逻辑)

## 凸棱判据阈值:接触法线的切向分量朝行进方向的投影 > 此值×|切向速度| ⇒ 凸棱飞出。
## 数据(2026-07-05 _diag_edge):滚棱时该投影 0.44~0.87,平地≈0,撞墙为负——0.1 稳妥分隔。
const CONVEX_EPS := 0.1

var _radius := 0.5
var _ray_normal := Vector3.ZERO   # _physics_process 的贴面射线结果,供 _integrate_forces 用
var _ray_dist := INF              # 射线命中距离(球心→命中点;INF=无命中)——B段近场衰减用
var _ray_convex_r := 0.0          # 射线命中点的局部凸半径(0=平面/凹/尖锐)——退行门只在凸圆角区生效
var _spawn := Transform3D.IDENTITY
var _spawn_heading := Vector3.FORWARD
# 11.0续:出生/复位重力方向+出生点速度。动地图(骨架)上出生点贴在会动的叶面上,
# skeleton_wave 每帧把 _spawn/_spawn_gravity/_spawn_velocity 刷到叶面当前位姿——R 复位
# 永远落回"模型上"且随面同速(×10 尺度叶面任意相位可达 30~45 m/s,静止出生追不上
# 退行的面,实测 2.5s 被甩开 56m;同速出生后相对加速度 ≤8m/s² ≪ 抓地预算)。
# 静态场景无人写它,恒 DOWN/零速=旧行为。
var _spawn_gravity := Vector3.DOWN
var _spawn_velocity := Vector3.ZERO
var _prev_grounded := false       # 上一物理步是否贴面(过渡弧速度输运用)
var _prev_gravity := Vector3.DOWN
var _prev_tan_speed := 0.0        # 上一步切向速度大小
# 凸棱判据的稳定面法线 + 历史锥检测(见面检测注释)。不随卷棱/上弧漂移是慢速判对的关键。
var _ref_up := Vector3.UP
var _cn_hist: Array[Vector3] = []
var _prev_had_contact := false
var _lean_now := 0.0              # 本帧凹凸倾角(输运的凸面门用;>EPS=凸转)
# 改进计划11.0(计划任务3"不过怎么办"授权):所站体接触点速度。动平台(骨架叶片等
# AnimatableBody3D)上,操控/阻尼一律在"相对平台"速度系里算——否则 ground_damp 把球往
# 世界静止拽(平台 5~9m/s 摆动 ⇒ 恒定 7~13m/s² 后滑,30s 必漂出叶缘,实测)。
# 静态几何接触点速度恒为 0,该补偿完全无感(回归安全)。
var _platform_vel := Vector3.ZERO

func _ready() -> void:
	_register_inputs()
	_spawn = global_transform
	_spawn_heading = heading
	var shape := $CollisionShape3D.shape as SphereShape3D
	if shape:
		_radius = shape.radius
	_star_q = PhysicsRayQueryParameters3D.new()
	_star_q.collision_mask = 1
	_star_q.exclude = [get_rid()]

## R 键复位:回出生点、清空状态(卡死/迷失时用)。出生点可能被动地图每帧刷新(见 _spawn_gravity 注)
func reset() -> void:
	global_transform = _spawn
	linear_velocity = _spawn_velocity   # 动平台出生点:随面同速(静态场景恒零)
	angular_velocity = Vector3.ZERO
	gravity_dir = _spawn_gravity
	heading = _spawn_heading
	airborne_time = 0.0
	clear_surface_state()

## 清空面检测状态——瞬移/复位后必调,否则残留的稳定基准会让落脚第一帧误判凸棱。
## 只需清 _prev_had_contact:下一帧有接触时(见面检测)会自动重锚 _ref_up 到真实落面。
func clear_surface_state() -> void:
	_ref_up = Vector3.UP
	_cn_hist.clear()
	_prev_had_contact = false
	_prev_grounded = false
	_platform_vel = Vector3.ZERO   # 11.0:瞬移/复位后不残留旧动平台参照系(评审确认项)
	_freeze_active = false         # 13.0:复位不残留旧飞出点的冻结窗
	_freeze_air_t = 0.0
	_move_up = -gravity_dir        # 14.0:复位即面基(不从上一段空中屏幕基慢慢混回)

func _physics_process(_dt: float) -> void:
	if not autopilot and Input.is_action_just_pressed("reset"):
		reset()
	# 贴面射线:沿当前 gravity_dir 探测可行驶面(layer 1)。一次投射双消费(修复计划8.0):
	# ①命中距 ≤stick_reach → 维持(微腾空跟踪面法线防抖);②命中距 ≤mag_field_range → B段吸附。
	var from := global_position
	var query := PhysicsRayQueryParameters3D.create(
		from, from + gravity_dir * maxf(mag_field_range, stick_reach), 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		_ray_normal = hit["normal"]
		_ray_dist = (hit["position"] as Vector3).distance_to(from)
		# 修复计划7.0 · T1:射线命中过渡弧也换解析法线(与接触路径同一处理,同用鸭子判定)
		_ray_convex_r = 0.0
		var rc = hit["collider"]
		if rc != null and rc.has_method("get_analytic_normal"):
			var an: Vector3 = rc.get_analytic_normal(global_position)
			if an.length_squared() > 1e-6:
				_ray_normal = an if an.dot(_ray_normal) >= 0.0 else -an
			if rc.has_method("get_convex_radius"):
				_ray_convex_r = rc.get_convex_radius(global_position)
	else:
		_ray_normal = Vector3.ZERO
		_ray_dist = INF
		_ray_convex_r = 0.0

	# 星型近场探测(9.0 任务1):14 向 + 重力向(上面那根,记作候选 0 号)= 15 向。
	# 只探测记录,不在此施力(施力在 _integrate_forces,且仅真离面)。副本是 MeshInstance
	# 无碰撞、掩码仅 layer 1——非行驶物永不入选。
	# 降频:全向力只在真离面施加——贴地时星型结果纯供 HUD,10Hz 足够(帧耗 1.03→~0.17ms);
	# 离面每帧全速(施力保真)。grounded 取上一物理步状态,离面首帧最多用 0.1s 旧值,冻结窗覆盖。
	_probe_tick += 1
	var probe_now: bool = omni_probe_enabled and ((not grounded) or _probe_tick % 6 == 0)
	if probe_now:
		_star_hits.clear()
		if _ray_normal.length_squared() > 1e-6:
			_star_hits.append([0, gravity_dir, _ray_dist, _ray_normal])
		mag_probe_dir = Vector3.ZERO
		mag_probe_dist = -1.0
	elif _star_hits.size() > 0 and _ray_normal.length_squared() > 1e-6:
		_star_hits[0] = [0, gravity_dir, _ray_dist, _ray_normal]   # 0号(脚下)仍每帧新鲜
	if probe_now and omni_probe_enabled:
		var _pt0 := Time.get_ticks_usec()
		var space := get_world_3d().direct_space_state
		_star_q.from = from
		var idx := 1
		for d in STAR_DIRS:
			if d.dot(gravity_dir) > 0.99:   # 与重力向重合的轴由 0 号兼任,跳过
				idx += 1
				continue
			_star_q.to = from + d * mag_field_range
			var h2 := space.intersect_ray(_star_q)
			if h2:
				var dist := (h2["position"] as Vector3).distance_to(from)
				var n2: Vector3 = h2["normal"]
				_star_hits.append([idx, d, dist, n2])
				# HUD 探测行:最近"侧向"候选。按命中面法线分类——法线近乎迎着重力(朝上)
				# 的是脚下类(斜向下射线打在脚边地板会误报侧向),侧墙(法线⊥重力)才算
				var sd := dist - _radius
				if n2.dot(-gravity_dir) < 0.5 and (mag_probe_dist < 0.0 or sd < mag_probe_dist):
					mag_probe_dist = sd
					mag_probe_dir = d
			idx += 1
		probe_usec_acc += Time.get_ticks_usec() - _pt0

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt := state.step

	# 1) 面检测(设计书 3.1;2026-07-05 _diag_edge 数据驱动重构):
	# 碰撞接触法线 = "撞上/贴着的面"。凸/凹判据 = 法线切向分量(垂直当前 up)· 行进方向:
	#   凹角/撞墙——面迎面竖起,法线朝后倒(切向·v<0)⇒ 接管换面(慢也接管,有真实接触);
	#   凸棱——面在身后倒下,法线朝行进方向倒(切向·v>0)⇒ 不接管,冻结重力,弹道飞出(3.1-B)。
	# 凸棱判据(设计书 3.1-B;2026-07-05 _diag_edge 数据驱动)。lean = 接触法线在
	# "相对稳定基准 _ref_up 的水平行进方向"上的投影:
	#   凸棱——法线朝行进方向倒(lean>0)⇒ 不接管,冻结重力,弹道飞出;
	#   凹角/撞墙——法线迎面(lean<0)⇒ 接管换面(慢也接管);平地 lean≈0 ⇒ 贴住。
	# 关键:_ref_up 不能从 gravity_dir 派生(卷棱时 up/heading 全被同步污染,lean 恒≈0)。
	# _ref_up 靠"历史锥"锚定:仅当接触法线最近 8 帧停在一个 2° 锥内(真贴稳某面)才吸附;
	# 卷棱/上弧期间法线单调漂移、超出锥→冻结在进入前的面,故任意慢速都能从倾斜第一刻判出凸。
	var v0 := state.linear_velocity
	var has_contact := false
	var cn := Vector3.ZERO
	var fillet_cn := Vector3.ZERO
	var on_fillet := false
	var smooth_r := 0.0   # 圆滑体接触点的局部凸半径(0=平/凹,无凸限)
	var pv_acc := Vector3.ZERO   # 接触点平台速度累计(11.0 动平台补偿)
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
		pv_acc += state.get_contact_collider_velocity_at_position(i)
		# 修复计划7.0 · T1:命中过渡弧时用解析法线替换面片法线(消 24 面片的 3.75° 台阶),
		# 让重力方向连续旋转、慢速过弧不再咔咔跳。判据/接管逻辑一律不动;解析法线对齐
		# 面片法线符号(an·n≥0)兜底,凹凸弧、任何朝向都稳。
		# ⚠️ 用 has_method 鸭子判定而非 `is FilletArc`:class_name 的全局注册在无头 -s
		# (编辑器未扫描 .godot 类缓存前)拿不到、会解析报错;鸭子判定与缓存无关、随时可跑。
		var col := state.get_contact_collider_object(i)
		if col != null and col.has_method("get_analytic_normal"):
			var an: Vector3 = col.get_analytic_normal(global_position)
			if an.length_squared() > 1e-6:
				fillet_cn += an if an.dot(n) >= 0.0 else -an
				on_fillet = true
				if col.has_method("get_convex_radius"):
					var cr: float = col.get_convex_radius(global_position)
					if cr > 0.0:
						smooth_r = cr if smooth_r <= 0.0 else minf(smooth_r, cr)
			else:
				cn += n
		else:
			cn += n
	# 弧接触优先:入弧/出弧接缝处球同时贴弧与相邻平面时,只取弧解析法线——否则会与被钉住的
	# 平面 facet(+Y地面/+X墙面)混合,等平面接触那帧突然消失时 cn 猛跳(实测弧内 12° 处 4.3°
	# 尖峰根因)。解析法线在弧两端已钳到平面法线,故忽略平面接触不产生任何不连续。
	if on_fillet:
		cn = fillet_cn
	if cn.length_squared() > 1e-6:
		cn = cn.normalized()
		has_contact = true
	# 平台速度:有接触=接触点均值;射线维持微腾空帧=沿用上帧(黏滞);真离面=清零
	if state.get_contact_count() > 0:
		_platform_vel = pv_acc / state.get_contact_count()
	elif not grounded:
		_platform_vel = Vector3.ZERO
	if diag_contacts:
		var fwd_d := v0 - _ref_up * v0.dot(_ref_up)
		var lean_d := (cn.dot(fwd_d.normalized()) if has_contact and fwd_d.length() > 0.05 else 0.0)
		trace.append("t=%d spd=%.2f lean=%.2f ref=%s cc=%d n=%s" % [
			Engine.get_physics_frames(), v0.length(), lean_d, str(_ref_up.snappedf(0.01)),
			state.get_contact_count(), str(cn.snappedf(0.01))])

	grounded = false
	if has_contact:
		if not _prev_had_contact:
			# 真落地/撞入(此前无接触):立即以此面为稳定基准
			_ref_up = cn
			_cn_hist.clear()
		var fwd := v0 - _ref_up * v0.dot(_ref_up)   # 相对稳定基准的水平行进速度
		var lean := (cn.dot(fwd.normalized()) if fwd.length() > 0.05 else 0.0)
		_lean_now = lean
		# 门用 _prev_had_contact(非 _prev_grounded):凸棱飞出那帧 grounded 转 false,
		# 但接触仍在——须继续判凸持续飞出,否则下一帧被迫接管、重力每隔帧卷一步。
		# 落地/撞入第一帧(上帧无接触)不判凸,直接接管。
		# 9.0/10.0·圆滑体分速豁免——"弧半径是关卡语言"的字面机制化:
		# 圆滑体(带解析法线)凸转时,速度 ≤ v_esc(r_local)=√((g+A)(r+球r))×1.15 才跟随
		# (低速吸着卷过棱);超速则按 3.1-B 凸棱铁律干脆飞出+冻结窗(小半径段=高速甩出点)。
		# 凹弧(fillet,无凸半径接口)与平面区(r=0)不受限;尖锐几何(Box 棱、端盖)铁律照旧。
		# ⚠️ 若不分速:接触那几帧重力跟随会把重力带偏 30-60°,冻结后指向"后下方"永久回拽,
		# 高速甩出在任何场强下都胎死腹中(10.0 实测三层剥洋葱的最深一层)。
		var smooth_hold := on_fillet
		if on_fillet and smooth_r > 0.0:
			var v_esc := sqrt((g_strength + mag_contact_accel) * (smooth_r + _radius)) * 1.15
			smooth_hold = v0.length() <= v_esc
		var convex := _prev_had_contact and lean > CONVEX_EPS and not smooth_hold
		if convex:
			# 9.0 任务3:凸棱飞出事件→刷新全向冻结窗(窗内全向只吸重力同侧,3.1-B 铁律:
			# 飞出瞬间绝不被刚离开的棱侧面回拽;窗后放开=从墙旁坠落被吸回贴上的目标体验)
			# 13.0 距离制:原点=飞出事件点;枢转期球几乎不动→天然维持冻结(免时间制的
			# "接触未断先倒数"补丁——9.0 那个 15 帧空档坑就此结构性消失)
			_freeze_active = true
			_freeze_origin = global_position
			_freeze_air_t = 0.0
		if not convex:
			gravity_dir = -cn
			grounded = true
			# 历史锥:接触法线最近 8 帧停在 2° 锥内=真贴稳→吸附基准;漂移期间超出→冻结
			_cn_hist.append(cn)
			if _cn_hist.size() > 8:
				_cn_hist.pop_front()
			if _cn_hist.size() >= 8 and cn.angle_to(_cn_hist[0]) < deg_to_rad(2.0):
				_ref_up = cn
	elif _ray_normal.length_squared() > 1e-6 and _ray_dist <= stick_reach \
			and (_ray_convex_r <= 0.0 or v0.dot(_ray_normal) < 1.0):
		# 无碰撞接触,只有短距射线:仅小角度维持(过渡弧微腾空),大角度跳变不接管。
		# ⚠️ 距离门 stick_reach:B段射程照到远处地板不算"贴面"(驶下台阶防隔空判贴地)。
		# ⚠️ 退行速度门(10.0 实测,仅凸圆角区生效·v·n<1):高速过圆角物理分离后,若无此门,
		# 维持会贴着弧面把重力带转 ~63° 才断,冻结的重力指向"后下方"→25m/s² 永久回拽,
		# 任何场强/落地台都救不了,甩出点必然回旋贴回(五档场强全灭的真凶)。
		# ⚠️ 判别维度是几何不是速度阈:平面/尖锐几何(无凸半径)不受门限——高速跳缝的
		# 解算器微弹必须被维持照常掩盖(速度阈方案实测把跳缝断开 1 步放大到 13 步)。
		if _ray_normal.angle_to(-gravity_dir) < deg_to_rad(max_stick_angle):
			gravity_dir = -_ray_normal
			grounded = true
			stick_fallback_count += 1   # 8.0任务1验收计数:A段吸附到位后高速过弧此路径应为0
	if not has_contact:
		_lean_now = 0.0
	_prev_had_contact = has_contact
	if not grounded and not has_contact:
		_cn_hist.clear()   # 真离面才清历史;卷棱飞出(有接触)时保留冻结的基准

	if grounded:
		if airborne_time > 0.25:
			last_fall_time = airborne_time
		airborne_time = 0.0
	else:
		airborne_time += dt   # 离面:gravity_dir 保持不变(3.1-B 规则)

	var up := -gravity_dir

	# 2) 移动方向:鼠标控视角,WASD 朝相机的前后左右移动(投影到当前切平面)。
	var move_dir := Vector3.ZERO
	if autopilot:
		# 测试驱动:auto_steer 转 heading,auto_throttle 沿 heading 前后
		if absf(auto_steer) > 0.001:
			heading = heading.rotated(up, -auto_steer * deg_to_rad(150.0) * dt).normalized()
		var hd := heading - up * heading.dot(up)
		if hd.length_squared() > 1e-4 and absf(auto_throttle) > 0.01:
			move_dir = hd.normalized() * auto_throttle
	else:
		var mv := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
		# 14.0 方案甲:操控面法线——空中=屏幕基 cam_up("所见即所按";取证:⊥冻结歪重力的
		# 旧操控面让 W 直接产生世界竖直推力,峰值 55 m/s² 定罪);贴面=面基 −gravity。
		# 混合只发生在"落面后 move_base_blend_time 窗内"(计划:落面瞬间与面基混合过渡)——
		# 窗外贴面稳态硬贴 up、零滞后:过弧/翻面时重力连续旋转(R3@8m/s ≈150°/s),若常态
		# 指数混合会拖出 ~12° 操控面滞后、出弧残差把输入漏进重力轴(T3⑥ 实测 5.4 m/s²)。
		if grounded:
			if _land_blend_left > 0.0:
				_land_blend_left -= dt
				_move_up = _move_up.slerp(up, minf(1.0,
					dt * 2.5 / maxf(move_base_blend_time, 0.01))).normalized() \
					if _move_up.dot(up) < 0.999999 and _move_up.dot(up) > -0.9999 else up
			else:
				_move_up = up
		else:
			_land_blend_left = move_base_blend_time   # 为下次落面备好过渡窗
			if _move_up.dot(cam_up) > 0.999999 or _move_up.dot(cam_up) < -0.9999:
				_move_up = cam_up
			else:
				_move_up = _move_up.slerp(cam_up, minf(1.0,
					dt * 2.5 / maxf(move_base_blend_time, 0.01))).normalized()
		var up_m := _move_up
		# 12.0 任务4:移动基 = 视线(cam_fwd,相机注入的原始视向)投影到当前操控面为主;
		# 看正上/正下时投影退化 → 回退"屏幕上方向"(cam_up)投影。两者在
		# [pole_blend_lo, pole_blend_hi] 模长带内线性混合;方向相反(仰视极点侧,拓扑上
		# 必然对峙)时不混合(合成会过零),按模式滞回硬选,防抖切。
		# 3.0 T3 的翻面过渡连续性由回退路径天然继承:翻面瞬间视线≈沿新重力(L≈0),
		# 屏幕上投影 = 旧"屏幕系+平行输运"的结果,按住 W 球向仍随画面连续转。
		# 14.0 后空中 up_m→cam_up:视线恒⊥屏幕上(L→1),极点回退仅在混合过渡期起作用。
		if mv.length_squared() > 1e-6:
			var f_t := cam_fwd - up_m * cam_fwd.dot(up_m)
			var l := f_t.length()
			var alt := cam_up - up_m * cam_up.dot(up_m)
			var primary := f_t / l if l > 1e-4 else Vector3.ZERO
			var alt_dir := alt.normalized() if alt.length_squared() > 1e-8 else Vector3.ZERO
			var fwd_move := Vector3.ZERO
			if alt_dir == Vector3.ZERO:
				fwd_move = primary          # 视线水平、屏幕上≈操控面法线的常态(回退向量此时无定义也用不上)
			elif l <= pole_blend_lo or primary == Vector3.ZERO:
				fwd_move = alt_dir
				_pole_move = true
			elif l >= pole_blend_hi:
				fwd_move = primary
				_pole_move = false
			elif primary.dot(alt_dir) >= 0.0:
				# 混合带内且同向(俯视极点侧):线性混合,连续过渡
				var w := (l - pole_blend_lo) / (pole_blend_hi - pole_blend_lo)
				var m := primary * w + alt_dir * (1.0 - w)
				fwd_move = m.normalized() if m.length_squared() > 1e-6 else alt_dir
			else:
				# 混合带内但对峙(仰视极点侧):滞回硬选,绝不合成(会过零抖切)
				fwd_move = alt_dir if _pole_move else primary
			if fwd_move != Vector3.ZERO:
				var right_move := fwd_move.cross(up_m)   # 屏幕右(旧约定 fwd×up,T1 镜像判据)
				move_dir = fwd_move * mv.y + right_move * mv.x   # 在操控面内
				# 14.0 任务3 红灯桩:注入歪斜移动基(绕屏幕右轴),断言自证用,游戏内恒 0
				if debug_skew_move != 0.0 and move_dir.length_squared() > 1e-6 \
						and right_move.length_squared() > 1e-6:
					move_dir = move_dir.rotated(right_move.normalized(), debug_skew_move)
	var move_mag := minf(move_dir.length(), 1.0)
	if move_mag > 0.01:
		move_dir = move_dir.normalized()
		# 14.0:heading/_last_move_dir 语义=切于行驶面(输运重建/相机初值用)——方案甲空中
		# move_dir 在屏幕面内、可含沿重力分量,存前投影回切平面,防污染贴面输运
		var md_t := move_dir - up * move_dir.dot(up)
		if md_t.length_squared() > 1e-4:
			_last_move_dir = md_t.normalized()
			if not autopilot:   # autopilot 下 heading 由 auto_steer 驱动,不被移动方向覆盖
				heading = _last_move_dir
	else:
		move_dir = Vector3.ZERO

	# 2.5) 过渡弧速度输运(设计书 3.1-A"撞墙≈无损拐弯上墙"的物理实现):
	# 贴面期间重力每转一步,速度矢量跟着转,切向速度大小恢复到上一步的量。
	# 高速过急弧时,解算器的去穿透冲量单步就能把切向速度整段杀光——
	# 此时沿(输运后的)最近移动方向重建速度。能量上界 = 上一步的速度,无凭空增速。
	# 9.0:输运加 has_contact 门——射线维持帧(无接触)不输运(凸圆滑体上会变人工轨道)。
	# 13.0:触发门 0.9999(0.81°/帧)→0.999994(0.2°/帧)——R30 大弧在 25m/s 的旋转率
	# 0.78°/帧落在旧门下方,输运不点火 → 解算器跟踪损耗 ~14%(V2b 实测);平地法线
	# 噪声 ~0.02°/帧,新门仍高一个量级。圆润化世界里大半径缓弧是常态,慢转必须也输运。
	# 10.0:再加凸面门(_lean_now ≤ EPS)——输运是给凹弧的(解算器杀切速→恢复,3.1-A);
	# 凸转(lean>0)时物理自己弯、解算器不捣乱,输运反而把速度整段掰下去(实测 12 m/s 过
	# r=0.35 甩出点,接触 3 帧内速度被从水平掰到 −60° 俯冲,"向前甩出"胎死腹中,场强无关)。
	if grounded and has_contact and _lean_now <= CONVEX_EPS \
			and _prev_grounded and _prev_gravity.dot(gravity_dir) < 0.999994 \
			and _prev_tan_speed > 0.05:
		var rot := Quaternion(_prev_gravity, gravity_dir)
		# 11.0:输运在"相对所站平台"速度系做(评审确认项)——世界系整段旋转会把平台
		# 携带分量也转过缝角并钳幅,跨叶片贴面过渡时注入 ∝携带速度的伪踢。
		# 静态几何 _platform_vel=0,与旧行为逐位一致;_prev_tan_speed 同步记相对切速。
		var v2: Vector3 = rot * (state.linear_velocity - _platform_vel)
		var vt2 := v2 - up * v2.dot(up)
		var cur := vt2.length()
		if cur > 0.2:
			v2 += vt2 * (_prev_tan_speed / cur - 1.0)          # 方向保留,大小恢复
		else:
			v2 = (v2 - vt2) + (rot * _last_move_dir) * _prev_tan_speed  # 被杀光:沿移动方向重建
		state.linear_velocity = v2 + _platform_vel

	# 3) 施力(14.0:每处施力同步记账进 acc_* 通道,单位 m/s²)
	acc_gravity = Vector3.ZERO
	acc_mag = Vector3.ZERO
	acc_input = Vector3.ZERO
	acc_damp = Vector3.ZERO
	acc_rescue = Vector3.ZERO
	move_dir_out = move_dir
	var g := g_strength * (1.0 if grounded else fall_accel_coeff)
	state.apply_central_force(gravity_dir * g * mass)
	acc_gravity = gravity_dir * g

	# 3.1) 磁吸(修复计划8.0·设计变更1 + 改进计划9.0·全向):只是附加力,
	# 面检测/凸棱判据/重力切换零改动。
	mag_contact_on = false
	mag_field_dist = -1.0
	mag_target_dir = Vector3.ZERO
	mag_target_dist = -1.0
	mag_target_side = false
	# 冻结窗只在接触真正断开后倒数:慢速绕棱枢转期(grounded=false 但接触仍在)lean 在阈值
	# 13.0 距离制+时间上限双门:距离解决高速免疫走廊(0.3s@80m/s=24m),时间上限救低速——
	# 0.5m/s 时 3m=6s 免疫,球顶着冻结的水平重力横漂不落(墙顶慢越实测"永不落面")。
	# 空中计时沿 9.0 教训:枢转期(has_contact)不计,防接触未断先耗窗。
	if _freeze_active:
		if not has_contact:
			_freeze_air_t += dt
		if (global_position - _freeze_origin).length() >= mag_freeze_dist \
				or _freeze_air_t >= 0.6:
			_freeze_active = false
	var span := maxf(mag_field_range - _radius, 0.01)
	if grounded and has_contact:
		# A段 接触吸附:沿−面法线恒定吸附(gravity_dir 本步刚被面检测设为−接触法线,
		# 语义是"面抓球"而非"重力加倍")。凸棱不接管帧 grounded=false 走不到这——接触断=吸附断。
		if mag_contact_accel > 0.0:
			state.apply_central_force(gravity_dir * mag_contact_accel * mass)
			acc_mag += gravity_dir * mag_contact_accel
			mag_contact_on = true
		_omni_idx = -1
	elif grounded:
		# 射线维持的微腾空帧——9.0 边界:贴面行驶维持现状(A段+沿重力旧B段),全向不生效
		# (否则沿墙开车被 0.8g 侧拽,驾驶毁)。旧 B段:重力同侧、随面距线性衰减。
		if _ray_normal.length_squared() > 1e-6 and _ray_normal.dot(-gravity_dir) > 0.0:
			var fd := maxf(_ray_dist - _radius, 0.0)
			var fk := clampf(1.0 - fd / span, 0.0, 1.0)
			if mag_field_accel > 0.0 and fk > 0.0:
				state.apply_central_force(-_ray_normal * mag_field_accel * fk * mass)
				acc_mag += -_ray_normal * mag_field_accel * fk
				mag_field_dist = fd
		_omni_idx = -1
	elif not has_contact:
		# 全向近场吸附(9.0 任务2):真离面。星型候选取"最近可行驶面"为唯一目标(带滞回,
		# 不做多面合力);脚下目标(0号=沿重力)维持 8.0 全额手感,侧向目标 ×side_scale、
		# 操杆再 ×input_scale;冻结窗内(凸棱刚飞出,任务3)非重力同侧的侧向候选整体排除。
		# 离面超射程→星型无命中→零力:弹道/长坠落不被污染。
		var best_i := -1
		var best_d := INF
		var best_n := Vector3.ZERO
		var best_dir := Vector3.ZERO
		var cur_d := INF
		var cur_rec: Array = []
		for rec in _star_hits:
			var n: Vector3 = rec[3]
			if int(rec[0]) != 0 and _freeze_active and n.dot(-gravity_dir) <= 0.15:
				continue   # 冻结窗:侧向且非重力同侧的面不参与(飞出瞬间绝不被棱侧回拽)
				# 13.0:同侧门 0→0.15 余量——唇口枢转会把重力带偏几度,竖直墙法线以
				# n·(−g)=+ε 穿过刀刃边界被误判"重力同侧"(A3 干脆度 0/10 实测根因)
			var dd: float = rec[2]
			if dd < best_d:
				best_d = dd
				best_i = int(rec[0])
				best_n = n
				best_dir = rec[1]
			if int(rec[0]) == _omni_idx:
				cur_d = dd
				cur_rec = rec
		# 滞回:已有目标仍在候选中时,新目标须比它近 mag_omni_hysteresis 倍才切换(防走廊抖吸)
		if _omni_idx >= 0 and not cur_rec.is_empty() and best_i != _omni_idx \
				and best_d * mag_omni_hysteresis >= cur_d:
			best_i = int(cur_rec[0])
			best_d = cur_rec[2]
			best_n = cur_rec[3]
			best_dir = cur_rec[1]
		_omni_idx = best_i
		if best_i >= 0:
			var is_side := best_i != 0
			var strength := mag_field_accel
			if is_side:
				strength *= mag_omni_side_scale
				if move_mag > 0.01:
					strength *= mag_omni_input_scale   # 操杆时侧向吸力让位操控
			var fd := maxf(best_d - _radius, 0.0)
			var fk := clampf(1.0 - fd / span, 0.0, 1.0)
			if strength > 0.0 and fk > 0.0:
				state.apply_central_force(-best_n * strength * fk * mass)
				acc_mag += -best_n * strength * fk
				mag_target_dir = best_dir
				mag_target_dist = fd
				mag_target_side = is_side
				if not is_side:
					mag_field_dist = fd   # 脚下通道沿用 8.0 仪表位
	else:
		_omni_idx = -1   # 凸棱飞出帧(有接触不接管):不吸(接触断=吸附断)

	var ctrl := 1.0 if grounded else air_control
	# 11.0:操控/阻尼在"相对所站平台"速度系(动平台上 ground_damp/turn_grip/max_speed
	# 才不与平台运动打架);静态几何 _platform_vel=0,与旧行为逐位一致。
	var v := state.linear_velocity - (_platform_vel if grounded else Vector3.ZERO)
	var v_tan := v - up * v.dot(up)

	if move_mag > 0.01:
		var along := v_tan.dot(move_dir)   # 当前速度在移动方向上的分量
		if along < 0.0:
			# 输入与运动反向 → 反向移动即减速(制动增强,更利落)
			state.apply_central_force(move_dir * accel * brake_strength * mass * move_mag * ctrl)
			acc_input += move_dir * accel * brake_strength * move_mag * ctrl
		elif along < max_speed:
			state.apply_central_force(move_dir * accel * mass * move_mag * ctrl)
			acc_input += move_dir * accel * move_mag * ctrl
		# 转向跟脚:衰减垂直移动方向的侧滑,让球朝按键方向走而非一味漂
		if grounded and turn_grip > 0.0:
			var lat := v_tan - move_dir * along
			state.apply_central_force(-lat * turn_grip * mass)
			acc_input += -lat * turn_grip
	elif grounded and ground_damp > 0.0:
		# 无输入:地面滑行阻尼(0=纯惯性,只靠反向键停)
		state.apply_central_force(-v_tan * ground_damp * mass)
		acc_damp += -v_tan * ground_damp

	if not grounded and v.length() > terminal_speed:
		state.apply_central_force(-v.normalized() * (v.length() - terminal_speed) * 2.0 * mass)
		acc_damp += -v.normalized() * (v.length() - terminal_speed) * 2.0

	# T4:空柱 AFK 救援——离面过久且无任何输入时,向场地中心极慢水平漂移。
	# 任意输入立即取消,永不干预主动操控;正常坠落 <rescue_after 不触发。
	rescue_active = false
	if not grounded and wrap_half.x != INF and airborne_time > rescue_after:
		if move_mag < 0.01:   # 无移动输入
			var to_c := rescue_center - state.transform.origin
			var horiz := to_c - up * to_c.dot(up)   # 垂直于当前重力的分量
			if horiz.length() > 0.5:
				state.apply_central_force(horiz.normalized() * accel * rescue_accel_frac * mass)
				acc_rescue += horiz.normalized() * accel * rescue_accel_frac
				rescue_active = true

	speed = v_tan.length() if grounded else v.length()

	# 段末记录,供下一步的过渡输运使用
	_prev_grounded = grounded
	_prev_gravity = gravity_dir
	var v_rel_end := state.linear_velocity - _platform_vel   # 11.0:相对平台切速(见输运段)
	_prev_tan_speed = (v_rel_end - up * v_rel_end.dot(up)).length()

	# 4) 回环瞬移:超出世界单元即从对侧回绕(物理层实现,视觉副本在 WorldWrap)
	var pos := state.transform.origin
	var off := Vector3.ZERO
	for ax in 3:
		if wrap_half[ax] == INF:
			continue
		var d: float = pos[ax] - wrap_center[ax]
		if d > wrap_half[ax]:
			off[ax] = -2.0 * wrap_half[ax]
		elif d < -wrap_half[ax]:
			off[ax] = 2.0 * wrap_half[ax]
	if off != Vector3.ZERO:
		var t := state.transform
		t.origin += off
		state.transform = t
		wrap_count += 1
		# 瞬移帧必须重置物理插值,否则插值系统在新旧位置间补间出一帧拖影
		# (《Demo计划》§3 穿帮点 3:瞬移隐形 = 球、相机、插值状态同帧全平移)
		call_deferred("reset_physics_interpolation")
		wrapped.emit(off)

	if trace_enabled:
		# 14.0 任务1扩展:附记 输入/磁吸通道加速度(世界系)与移动基输出,空中漂移取证用
		trace.append("tick=%d g=%s spd=%5.1f grd=%s air=%.2f pos=%s ai=%s am=%s mv=%s" % [
			Engine.get_physics_frames(), str(gravity_dir.snappedf(0.01)), speed,
			"√" if grounded else "×", airborne_time,
			str(state.transform.origin.snappedf(0.1)), str(acc_input.snappedf(0.1)),
			str(acc_mag.snappedf(0.1)), str(move_dir_out.snappedf(0.01))])

## 代码注册输入(避免手写 project.godot 的 [input] 段;无头测试同样可用)
## WASD = 相对相机的前后左右移动;鼠标由 camera_rig 直接读 MouseMotion 控视角
func _register_inputs() -> void:
	_ensure_action("move_forward", [KEY_W, KEY_UP])
	_ensure_action("move_back", [KEY_S, KEY_DOWN])
	_ensure_action("move_left", [KEY_A, KEY_LEFT])
	_ensure_action("move_right", [KEY_D, KEY_RIGHT])
	_ensure_action("reset", [KEY_R])

func _ensure_action(action: String, keys: Array) -> void:
	if InputMap.has_action(action):
		return
	InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)

static func _any_perpendicular(u: Vector3) -> Vector3:
	var a := Vector3.RIGHT if absf(u.x) < 0.9 else Vector3.UP
	return u.cross(a).normalized()
