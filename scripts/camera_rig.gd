extends Node3D
## 第三人称追踪相机——up 矢量以可调速度/曲线追 -gravity_dir。
## 这是 P0 成败的核心参数组(《Demo计划》§3、§5):旋转速度与曲线都在 Inspector 上调。

@export var ball_path: NodePath

@export_group("跟随")
@export var distance := 7.0        ## 相机后撤距离
@export var height := 3.0          ## 相机抬升高度
@export var pos_smooth := 12.0     ## 位置平滑速率 /s(越大跟得越紧)
@export var look_ahead := 1.5      ## 视线瞄准点在球前方的提前量

@export_group("旋转")
@export var rot_speed_deg := 225.0 ## 旋转追赶速度 °/s(默认 225 = 90°用0.4s,§5 初始值)
@export_enum("EaseInOut", "Linear", "EaseOut") var rot_curve := 0  ## 旋转曲线(§5 备选项)
@export var fov := 75.0            ## 视场角(速度感包装 P4 再动,先给旋钮)

var _ball   # 球节点(动态类型,访问其 heading/gravity_dir 等脚本属性)
var _quat := Quaternion.IDENTITY
var _ang_vel := Vector3.ZERO       # EaseInOut(弹簧)模式的角速度状态
var _pos := Vector3.ZERO

@onready var _cam: Camera3D = $Camera3D

func _ready() -> void:
	_ball = get_node_or_null(ball_path)
	_cam.fov = fov
	if _ball:
		_ball.wrapped.connect(_on_wrapped)
		_pos = _ball.global_position
		_quat = Quaternion(Basis.looking_at(_ball.heading, -_ball.gravity_dir))

func _on_wrapped(off: Vector3) -> void:
	# 球回环瞬移时相机同步平移,视角零跳变
	_pos += off
	global_position += off

func _physics_process(dt: float) -> void:
	if _ball == null:
		return
	# 位置:指数平滑跟随
	_pos = _pos.lerp(_ball.global_position, 1.0 - exp(-pos_smooth * dt))

	# 姿态目标:up = -重力方向,forward = 球的航向
	var up: Vector3 = -_ball.gravity_dir
	var fwd: Vector3 = _ball.heading
	fwd = (fwd - up * fwd.dot(up)).normalized()
	var target := Quaternion(Basis.looking_at(fwd, up))
	_quat = _chase(_quat, target, dt)

	global_position = _pos
	global_basis = Basis(_quat)

	# 相机挂在球后上方;与球之间被墙挡住时沿视线拉近
	var want := _pos + Basis(_quat) * Vector3(0.0, height, distance)
	var query := PhysicsRayQueryParameters3D.create(_pos, want, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	_cam.global_position = (hit["position"] + hit["normal"] * 0.4) if hit else want
	_cam.look_at(_pos + fwd * look_ahead + up * 1.0, up)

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
			var omega := 6.0 / t90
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
