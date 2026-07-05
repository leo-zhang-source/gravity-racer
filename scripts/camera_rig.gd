extends Node3D
## 第三人称追踪相机 v2(问题清单 #1):
## - 球锁定在画面固定位置:位置硬跟随球心,视线目标 = 球心 + up×aim_up,
##   构图不随速度/所贴面变化(aim_up 越大球在画面越靠下,默认约 40% 高度处)
## - up 矢量按可调速度+曲线追 -gravity_dir(P0 成败核心参数)
## - 吊臂做球形扫掠(collide_margin)——扫掠安全长度绝对优先,相机永不穿几何;
##   被压缩时瞬时收、解除后平滑放(recover_speed),不会来回"呼吸"
## - 回环瞬移收 wrapped 信号同步平移;球大位移(复位)时整体瞬时对齐

@export var ball_path: NodePath

@export_group("构图")
@export var distance := 7.0        ## 吊臂长度(球后方)
@export var height := 3.0          ## 吊臂抬升
@export var aim_up := 1.2          ## 视线目标在球上方的偏移;调它改变球的画面高度
@export var fov := 75.0

@export_group("跟随")
@export var pos_smooth := 0.0      ## 位置平滑 /s;0=硬锁定(构图固定,推荐)
@export var rot_speed_deg := 225.0 ## 旋转追赶速度 °/s(默认 90° 用 0.4s,§5 初始值)
@export_enum("EaseInOut", "Linear", "EaseOut") var rot_curve := 0  ## 旋转曲线(§5 备选项)
@export var snap_jump_dist := 8.0  ## 球单步位移超此值(非回环)→ 相机瞬时对齐(复位用)

@export_group("遮挡")
@export var collide_margin := 0.35 ## 吊臂扫掠球半径(#1 验收:≥0.3m)
@export var recover_speed := 6.0   ## 遮挡解除后臂长恢复速度 m/s(收缩不平滑,防穿帮)

var _ball   # 球节点(动态类型,访问其 heading/gravity_dir 等脚本属性)
var _quat := Quaternion.IDENTITY
var _ang_vel := Vector3.ZERO       # EaseInOut(弹簧)模式的角速度状态
var _pos := Vector3.ZERO
var _arm_len := -1.0               # 当前有效臂长(-1=未初始化)
var _last_ball_pos := Vector3.ZERO
var _probe := SphereShape3D.new()

@onready var _cam: Camera3D = $Camera3D

func _ready() -> void:
	_ball = get_node_or_null(ball_path)
	_cam.fov = fov
	_probe.radius = collide_margin
	if _ball:
		_ball.wrapped.connect(_on_wrapped)
		_pos = _ball.global_position
		_last_ball_pos = _pos
		_quat = Quaternion(Basis.looking_at(_ball.heading, -_ball.gravity_dir))

func _on_wrapped(off: Vector3) -> void:
	# 球回环瞬移:相机同步平移,视角零跳变(瞬移隐形的相机侧前提);
	# 并重置物理插值,防插值系统在瞬移帧补间出拖影
	_pos += off
	_last_ball_pos += off
	global_position += off
	call_deferred("reset_physics_interpolation")
	_cam.call_deferred("reset_physics_interpolation")

func _physics_process(dt: float) -> void:
	if _ball == null:
		return
	# 让 fov/collide_margin 与其它旋钮一样即调即生效(边跑边调参)
	_cam.fov = fov
	_probe.radius = collide_margin

	var bp: Vector3 = _ball.global_position
	var jumped := bp.distance_to(_last_ball_pos) > snap_jump_dist
	_last_ball_pos = bp

	# 位置:默认硬锁(球在画面位置恒定);pos_smooth>0 时指数平滑
	_pos = bp if (pos_smooth <= 0.0 or jumped) else _pos.lerp(bp, 1.0 - exp(-pos_smooth * dt))

	# 姿态目标:up = -重力方向,forward = 球的航向
	var up: Vector3 = -_ball.gravity_dir
	var fwd: Vector3 = _ball.heading
	fwd = (fwd - up * fwd.dot(up)).normalized()
	var target := Quaternion(Basis.looking_at(fwd, up))
	if jumped:
		_quat = target
		_ang_vel = Vector3.ZERO   # 弹簧角速度必须同时清零,否则 snap 后残留速度甩镜头
	else:
		_quat = _chase(_quat, target, dt)
	global_position = _pos
	global_basis = Basis(_quat)

	# ⚠️ 焦点与 look_at 一律用"追赶后"的 up(出自 _quat)——它与吊臂恒成固定角,
	# 永不共线;若用瞬时 -gravity_dir,重力单帧硬翻时追赶滞后可超 66.8°,
	# 吊臂会扫过 up 造成画面 180° 滚转,焦点也会单帧跳 aim_up*√2 米
	var up_s: Vector3 = Basis(_quat) * Vector3.UP

	# 吊臂:从视线焦点向期望机位做球形扫掠,瞬时收/平滑放
	# 扫掠安全长度绝对优先(#1 验收"相机永不穿几何"是硬标准,球暂时变大可接受)
	var boom: Vector3 = Basis(_quat) * Vector3(0.0, height, distance)
	var boom_len := boom.length()
	var focus := _pos + up_s * aim_up
	var want_len := minf(_cast_boom(focus, boom), boom_len)
	if _arm_len < 0.0 or jumped or want_len < _arm_len:
		_arm_len = want_len
	else:
		_arm_len = minf(_arm_len + recover_speed * dt, want_len)
	_cam.global_position = focus + boom / boom_len * _arm_len
	_cam.look_at(focus, up_s)

## 球形扫掠焦点→机位,返回吊臂方向上的安全长度(带 margin,永不穿几何)
func _cast_boom(from: Vector3, boom: Vector3) -> float:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _probe
	params.transform = Transform3D(Basis(), from)
	params.motion = boom
	params.collision_mask = 1
	var res := get_world_3d().direct_space_state.cast_motion(params)
	var frac: float = res[0] if res.size() > 0 else 1.0
	return boom.length() * frac

## 三种旋转追赶曲线;rot_speed_deg 统一换算为"90° 校正约需 90/rot_speed 秒"
func _chase(cur: Quaternion, target: Quaternion, dt: float) -> Quaternion:
	var t90 := 90.0 / maxf(rot_speed_deg, 1.0)
	match rot_curve:
		1:  # Linear:恒角速度
			var ang := cur.angle_to(target)
			if ang < 1e-4:
				_ang_vel = Vector3.ZERO
				return target
			return cur.slerp(target, minf(1.0, deg_to_rad(rot_speed_deg) * dt / ang))
		2:  # EaseOut:指数趋近(起步快收尾慢),t90 时完成约 90%
			return cur.slerp(target, 1.0 - exp(-(2.3 / t90) * dt))
		_:  # EaseInOut:临界阻尼弹簧(慢起-快中-慢收),t90 内基本到位
			# 半隐式欧拉稳定条件 omega*dt<2(60Hz→omega<120),钳制防调参过猛时积分发散
			var omega := minf(6.0 / t90, 100.0)
			var err := target * cur.inverse()
			if err.w < 0.0:  # 取短弧
				err = Quaternion(-err.x, -err.y, -err.z, -err.w)
			var an := err.get_angle()
			var err_vec := err.get_axis() * an if an > 1e-5 else Vector3.ZERO
			_ang_vel += (err_vec * omega * omega - 2.0 * omega * _ang_vel) * dt
			var step := _ang_vel * dt
			var l := step.length()
			if l > 1e-6:
				cur = Quaternion(step / l, l) * cur
			return cur.normalized()
