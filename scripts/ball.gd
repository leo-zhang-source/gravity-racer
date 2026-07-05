extends RigidBody3D
## 手感验证 Demo——球体控制器(《Demo计划_手感验证》§3)
## 核心规则:撞上的面接住你(接触法线→重力),离开的面不会(离面时重力方向冻结)。
## 所有 @export 即 §5 参数日志表里的旋钮,在 Inspector 的 Ball 节点上调。

signal wrapped(offset: Vector3)   # 回环瞬移时发出(相机同步位移用)

@export_group("重力")
@export var g_strength := 25.0            ## 重力强度 m/s²
@export var fall_accel_coeff := 1.0       ## 坠落加速系数(1=关;>1 离面时重力按此倍率增强)
@export var stick_ray_factor := 1.8       ## 贴面射线长度 = 球半径 × 此系数(防过渡弧上微腾空)
@export var terminal_speed := 45.0        ## 坠落速度上限(防无限加速到失控)

@export_group("驱动")
@export var accel := 30.0                 ## 油门加速度 m/s²
@export var brake_decel := 45.0           ## 刹车减速度 m/s²
@export var reverse_accel := 15.0         ## 倒车加速度 m/s²
@export var reverse_speed_cap := 6.0      ## 倒车最高速 m/s
@export var max_speed := 22.0             ## 前进速度软上限 m/s
@export var steer_speed_deg := 150.0      ## 转向角速度 °/s
@export var grip := 6.0                   ## 横向抓地:侧滑速度衰减率 /s(越大越"扎实")
@export var air_control := 0.85           ## 空中操控系数(相对地面,计划书已定 0.85)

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

# 无头测试用自动驾驶(-1..1)与逐步遥测
var autopilot := false
var auto_throttle := 0.0
var auto_steer := 0.0
var trace_enabled := false
var trace: Array = []

var _radius := 0.5
var _ray_normal := Vector3.ZERO   # _physics_process 的贴面射线结果,供 _integrate_forces 用
var _spawn := Transform3D.IDENTITY
var _spawn_heading := Vector3.FORWARD
var _prev_grounded := false       # 上一物理步是否贴面(过渡弧速度输运用)
var _prev_gravity := Vector3.DOWN
var _prev_tan_speed := 0.0        # 上一步切向速度大小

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

func _physics_process(_dt: float) -> void:
	if not autopilot and Input.is_action_just_pressed("reset"):
		reset()
	# 贴面射线:沿当前 gravity_dir 短距离探测可行驶面(layer 1)。
	# 作用:过渡弧上偶发微腾空时仍持续跟踪面法线,防止重力抖动。
	var from := global_position
	var query := PhysicsRayQueryParameters3D.create(
		from, from + gravity_dir * _radius * stick_ray_factor, 1, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	_ray_normal = hit["normal"] if hit else Vector3.ZERO

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt := state.step

	# 1) 面检测:接触法线优先("撞上的面接住你"),其次贴面射线;都没有=离面
	var n := Vector3.ZERO
	for i in state.get_contact_count():
		n += state.get_contact_local_normal(i)
	if n.length_squared() < 1e-6:
		n = _ray_normal
	# 3.1-B:凸棱一律飞出(v0.4 已删除"贴棱卷过")。判据是法线的偏转方向:
	# 凹角/过渡弧上,法线朝行进方向的反向偏转(Δn·v<0,面迎面转来);
	# 凸棱上,球绕棱转动,法线朝行进方向连续偏转(Δn·v>0,面在身后倒下)——
	# 后者不得接管重力:冻结重力、判离面,球以弹道飞出。
	# 注意不能用 n·v 判:绕棱转动时球始终"压着"扫过的法线,n·v 恒≈负。
	var v0 := state.linear_velocity
	if n.length_squared() > 1e-6 and _prev_grounded and v0.length() > 0.5:
		var dn := n.normalized() - (-_prev_gravity)
		if dn.dot(v0) > 0.01 * v0.length():
			n = Vector3.ZERO
	grounded = n.length_squared() > 1e-6
	if grounded:
		gravity_dir = -n.normalized()
		if airborne_time > 0.25:
			last_fall_time = airborne_time
		airborne_time = 0.0
	else:
		airborne_time += dt   # 离面:gravity_dir 保持不变(3.1-B 规则)

	var up := -gravity_dir

	# 2) 航向:平行输运到当前切平面(过渡弧上随面连续旋转),再叠加转向输入
	var throttle := auto_throttle if autopilot else Input.get_axis("brake", "throttle")
	var steer := auto_steer if autopilot else Input.get_axis("steer_left", "steer_right")
	var h := heading - up * heading.dot(up)
	if h.length_squared() < 1e-4:
		# 退化(航向恰与新面垂直):用切向速度兜底
		var vt0 := state.linear_velocity - up * state.linear_velocity.dot(up)
		h = vt0 if vt0.length_squared() > 1e-4 else _any_perpendicular(up)
	heading = h.normalized().rotated(up, -steer * deg_to_rad(steer_speed_deg) * dt)

	# 2.5) 过渡弧速度输运(设计书 3.1-A"撞墙≈无损拐弯上墙"的物理实现):
	# 贴面期间重力每转一步,速度矢量跟着转,切向速度大小恢复到上一步的量。
	# 高速过急弧时,解算器的去穿透冲量单步就能把切向速度整段杀光——
	# 此时沿(已平行输运的)航向重建速度。能量上界 = 上一步的速度,无凭空增速。
	if grounded and _prev_grounded and _prev_gravity.dot(gravity_dir) < 0.9999 \
			and _prev_tan_speed > 0.05:
		var rot := Quaternion(_prev_gravity, gravity_dir)
		var v2: Vector3 = rot * state.linear_velocity
		var vt2 := v2 - up * v2.dot(up)
		var cur := vt2.length()
		if cur > 0.2:
			v2 += vt2 * (_prev_tan_speed / cur - 1.0)      # 方向保留,大小恢复
		else:
			v2 = (v2 - vt2) + heading * _prev_tan_speed    # 被杀光:沿航向重建
		state.linear_velocity = v2

	# 3) 施力
	var g := g_strength * (1.0 if grounded else fall_accel_coeff)
	state.apply_central_force(gravity_dir * g * mass)

	var ctrl := 1.0 if grounded else air_control
	var v := state.linear_velocity
	var v_tan := v - up * v.dot(up)
	var fwd_speed := v_tan.dot(heading)

	if throttle > 0.0 and fwd_speed < max_speed:
		state.apply_central_force(heading * accel * mass * throttle * ctrl)
	elif throttle < 0.0:
		if fwd_speed > 0.5:
			state.apply_central_force(-v_tan.normalized() * brake_decel * mass * -throttle * ctrl)
		elif fwd_speed > -reverse_speed_cap:
			state.apply_central_force(-heading * reverse_accel * mass * -throttle * ctrl)

	if grounded:
		# 横向抓地:衰减垂直于航向的侧滑分量
		var lat := v_tan - heading * fwd_speed
		state.apply_central_force(-lat * grip * mass)
	elif v.length() > terminal_speed:
		state.apply_central_force(-v.normalized() * (v.length() - terminal_speed) * 2.0 * mass)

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
func _register_inputs() -> void:
	_ensure_action("throttle", [KEY_W, KEY_UP])
	_ensure_action("brake", [KEY_S, KEY_DOWN])
	_ensure_action("steer_left", [KEY_A, KEY_LEFT])
	_ensure_action("steer_right", [KEY_D, KEY_RIGHT])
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
