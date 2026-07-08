extends RigidBody3D
## 手感验证 Demo——球体控制器(《Demo计划_手感验证》§3)
## 核心规则:撞上的面接住你(接触法线→重力),离开的面不会(离面时重力方向冻结)。
## 所有 @export 即 §5 参数日志表里的旋钮,在 Inspector 的 Ball 节点上调。

signal wrapped(offset: Vector3)   # 回环瞬移时发出(相机同步位移用)

@export_group("重力")
@export var g_strength := 25.0            ## 重力强度 m/s²
@export var fall_accel_coeff := 1.0       ## 坠落加速系数(1=关;>1 离面时重力按此倍率增强)
@export var stick_ray_factor := 1.8       ## 贴面射线长度 = 球半径 × 此系数(防过渡弧上微腾空)
@export var max_stick_angle := 30.0       ## 贴面射线维持的最大角度°(超过=大角度跳变,不接管;防悬棱卷面)
@export var terminal_speed := 45.0        ## 坠落速度上限(防无限加速到失控)

@export_group("驱动(鼠标视角 + WASD 相对移动)")
@export var accel := 30.0                 ## 移动加速度 m/s²(朝相机方向)
@export var max_speed := 22.0             ## 速度软上限 m/s
@export var brake_strength := 1.6         ## 反向制动倍率:按与运动反向的键额外减速(1=仅自然反向力)
@export var turn_grip := 6.0              ## 转向跟脚:衰减垂直移动方向的侧滑 /s(大=跟脚,0=纯漂移)
@export var ground_damp := 1.0            ## 无输入地面滑行阻尼 /s(0=纯惯性,只靠反向键停)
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

# 移动基向量(相机每帧注入:相机屏幕前方/右方/上方,世界坐标)。球据此在切平面驱动。
var cam_fwd := Vector3.FORWARD
var cam_right := Vector3.RIGHT
var cam_up := Vector3.UP

# 无头测试用自动驾驶:沿 heading 驱动(auto_throttle 前后、auto_steer 转 heading),绕开相机
var autopilot := false
var auto_throttle := 0.0
var auto_steer := 0.0
var _last_move_dir := Vector3.FORWARD   # 最近一次非零移动方向(速度输运兜底/相机初值)
var trace_enabled := false
var trace: Array = []
var diag_contacts := false        # T1 诊断:逐步记录原始接触法线+冲量(拿数据用,不改逻辑)

## 凸棱判据阈值:接触法线的切向分量朝行进方向的投影 > 此值×|切向速度| ⇒ 凸棱飞出。
## 数据(2026-07-05 _diag_edge):滚棱时该投影 0.44~0.87,平地≈0,撞墙为负——0.1 稳妥分隔。
const CONVEX_EPS := 0.1

var _radius := 0.5
var _ray_normal := Vector3.ZERO   # _physics_process 的贴面射线结果,供 _integrate_forces 用
var _spawn := Transform3D.IDENTITY
var _spawn_heading := Vector3.FORWARD
var _prev_grounded := false       # 上一物理步是否贴面(过渡弧速度输运用)
var _prev_gravity := Vector3.DOWN
var _prev_tan_speed := 0.0        # 上一步切向速度大小
# 凸棱判据的稳定面法线 + 历史锥检测(见面检测注释)。不随卷棱/上弧漂移是慢速判对的关键。
var _ref_up := Vector3.UP
var _cn_hist: Array[Vector3] = []
var _prev_had_contact := false

func _ready() -> void:
	_register_inputs()
	_spawn = global_transform
	_spawn_heading = heading
	var shape := $CollisionShape3D.shape as SphereShape3D
	if shape:
		_radius = shape.radius

## R 键复位:回出生点、清空状态(卡死/迷失时用)
func reset() -> void:
	global_transform = _spawn
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	gravity_dir = Vector3.DOWN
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

func _physics_process(_dt: float) -> void:
	if not autopilot and Input.is_action_just_pressed("reset"):
		reset()
	# 贴面射线:沿当前 gravity_dir 短距离探测可行驶面(layer 1)。
	# 作用:过渡弧上偶发微腾空时仍持续跟踪面法线,防止重力抖动。
	var from := global_position
	var query := PhysicsRayQueryParameters3D.create(
		from, from + gravity_dir * _radius * stick_ray_factor, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit:
		_ray_normal = hit["normal"]
		# 修复计划7.0 · T1:射线命中过渡弧也换解析法线(与接触路径同一处理,同用鸭子判定)
		var rc = hit["collider"]
		if rc != null and rc.has_method("get_analytic_normal"):
			var an: Vector3 = rc.get_analytic_normal(global_position)
			if an.length_squared() > 1e-6:
				_ray_normal = an if an.dot(_ray_normal) >= 0.0 else -an
	else:
		_ray_normal = Vector3.ZERO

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
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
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
		# 门用 _prev_had_contact(非 _prev_grounded):凸棱飞出那帧 grounded 转 false,
		# 但接触仍在——须继续判凸持续飞出,否则下一帧被迫接管、重力每隔帧卷一步。
		# 落地/撞入第一帧(上帧无接触)不判凸,直接接管。
		var convex := _prev_had_contact and lean > CONVEX_EPS
		if not convex:
			gravity_dir = -cn
			grounded = true
			# 历史锥:接触法线最近 8 帧停在 2° 锥内=真贴稳→吸附基准;漂移期间超出→冻结
			_cn_hist.append(cn)
			if _cn_hist.size() > 8:
				_cn_hist.pop_front()
			if _cn_hist.size() >= 8 and cn.angle_to(_cn_hist[0]) < deg_to_rad(2.0):
				_ref_up = cn
	elif _ray_normal.length_squared() > 1e-6:
		# 无碰撞接触,只有射线:仅小角度维持(过渡弧微腾空),大角度跳变不接管
		if _ray_normal.angle_to(-gravity_dir) < deg_to_rad(max_stick_angle):
			gravity_dir = -_ray_normal
			grounded = true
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
		# T3:先在相机屏幕系合成移动方向(cam_fwd/cam_right 已⊥cam_up),再平行输运到球切平面。
		# 过渡期(相机 up 以 225°/s 慢追、球 up 翻面已跳)两坐标系分歧靠此旋转消除——
		# 按住 W 时球向随画面连续转、不"抢方向盘";稳态 cam_up≈up 时旋转≈单位阵。
		var move_screen := cam_fwd * mv.y + cam_right * mv.x
		if move_screen.length_squared() > 1e-6:
			if cam_up.dot(up) > -0.9999:
				move_dir = Quaternion(cam_up, up) * move_screen   # 相机系→球系
			else:
				move_dir = move_screen                            # up 反平行的极端退化
			move_dir = move_dir - up * move_dir.dot(up)           # 保投影到切平面(防数值误差)
	var move_mag := minf(move_dir.length(), 1.0)
	if move_mag > 0.01:
		move_dir = move_dir.normalized()
		_last_move_dir = move_dir
		if not autopilot:   # autopilot 下 heading 由 auto_steer 驱动,不被移动方向覆盖
			heading = move_dir
	else:
		move_dir = Vector3.ZERO

	# 2.5) 过渡弧速度输运(设计书 3.1-A"撞墙≈无损拐弯上墙"的物理实现):
	# 贴面期间重力每转一步,速度矢量跟着转,切向速度大小恢复到上一步的量。
	# 高速过急弧时,解算器的去穿透冲量单步就能把切向速度整段杀光——
	# 此时沿(输运后的)最近移动方向重建速度。能量上界 = 上一步的速度,无凭空增速。
	if grounded and _prev_grounded and _prev_gravity.dot(gravity_dir) < 0.9999 \
			and _prev_tan_speed > 0.05:
		var rot := Quaternion(_prev_gravity, gravity_dir)
		var v2: Vector3 = rot * state.linear_velocity
		var vt2 := v2 - up * v2.dot(up)
		var cur := vt2.length()
		if cur > 0.2:
			v2 += vt2 * (_prev_tan_speed / cur - 1.0)          # 方向保留,大小恢复
		else:
			v2 = (v2 - vt2) + (rot * _last_move_dir) * _prev_tan_speed  # 被杀光:沿移动方向重建
		state.linear_velocity = v2

	# 3) 施力
	var g := g_strength * (1.0 if grounded else fall_accel_coeff)
	state.apply_central_force(gravity_dir * g * mass)

	var ctrl := 1.0 if grounded else air_control
	var v := state.linear_velocity
	var v_tan := v - up * v.dot(up)

	if move_mag > 0.01:
		var along := v_tan.dot(move_dir)   # 当前速度在移动方向上的分量
		if along < 0.0:
			# 输入与运动反向 → 反向移动即减速(制动增强,更利落)
			state.apply_central_force(move_dir * accel * brake_strength * mass * move_mag * ctrl)
		elif along < max_speed:
			state.apply_central_force(move_dir * accel * mass * move_mag * ctrl)
		# 转向跟脚:衰减垂直移动方向的侧滑,让球朝按键方向走而非一味漂
		if grounded and turn_grip > 0.0:
			var lat := v_tan - move_dir * along
			state.apply_central_force(-lat * turn_grip * mass)
	elif grounded and ground_damp > 0.0:
		# 无输入:地面滑行阻尼(0=纯惯性,只靠反向键停)
		state.apply_central_force(-v_tan * ground_damp * mass)

	if not grounded and v.length() > terminal_speed:
		state.apply_central_force(-v.normalized() * (v.length() - terminal_speed) * 2.0 * mass)

	# T4:空柱 AFK 救援——离面过久且无任何输入时,向场地中心极慢水平漂移。
	# 任意输入立即取消,永不干预主动操控;正常坠落 <rescue_after 不触发。
	rescue_active = false
	if not grounded and wrap_half.x != INF and airborne_time > rescue_after:
		if move_mag < 0.01:   # 无移动输入
			var to_c := rescue_center - state.transform.origin
			var horiz := to_c - up * to_c.dot(up)   # 垂直于当前重力的分量
			if horiz.length() > 0.5:
				state.apply_central_force(horiz.normalized() * accel * rescue_accel_frac * mass)
				rescue_active = true

	speed = v_tan.length() if grounded else v.length()

	# 段末记录,供下一步的过渡输运使用
	_prev_grounded = grounded
	_prev_gravity = gravity_dir
	_prev_tan_speed = (state.linear_velocity - up * state.linear_velocity.dot(up)).length()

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
		trace.append("tick=%d g=%s spd=%5.1f grd=%s air=%.2f pos=%s" % [
			Engine.get_physics_frames(), str(gravity_dir.snappedf(0.01)), speed,
			"√" if grounded else "×", airborne_time,
			str(state.transform.origin.snappedf(0.1))])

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
