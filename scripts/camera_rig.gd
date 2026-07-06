extends Node3D
## 第三人称鼠标轨道相机(v3:操控改版)
## - 鼠标自由控视角:X→yaw(绕当前 up 转)、Y→pitch(俯仰)
## - up 平滑追 -gravity_dir(翻面防眩晕核心);yaw 存进世界前向量 _fwd,重力翻转时
##   把 _fwd 随 up 一起平行输运,视角连续不跳
## - 每帧把"相机水平前方/右方"注入球(ball.cam_fwd/cam_right),WASD 据此相对移动
## - 吊臂球形扫掠防穿墙;回环瞬移同步平移;鼠标捕获,ESC 释放/点击重捕获

@export var ball_path: NodePath

@export_group("视角")
@export var mouse_sensitivity := 0.22   ## 鼠标灵敏度 °/px
@export var invert_y := false           ## 反转俯仰
@export var pitch_min_deg := -35.0      ## 俯仰下限(往上看)
@export var pitch_max_deg := 78.0       ## 俯仰上限(往下俯看球顶)
@export var default_pitch_deg := 18.0   ## 初始俯仰(略高于球)

@export_group("构图")
@export var distance := 7.0             ## 相机到球距离
@export var aim_up := 1.0               ## 视线焦点在球上方偏移(球在画面高度)
@export var fov := 75.0
@export var up_rot_speed_deg := 225.0   ## up 追重力方向速度 °/s(90°用0.4s;翻面防眩晕核心)

@export_group("遮挡")
@export var collide_margin := 0.35      ## 吊臂扫掠球半径(相机永不穿几何)
@export var recover_speed := 6.0        ## 遮挡解除后臂长恢复速度 m/s

var _ball
var _up := Vector3.UP           # 平滑追 -gravity_dir 的相机上方向
var _fwd := Vector3.FORWARD     # 世界前向量(⊥_up),承载 yaw;重力翻转时随 _up 平行输运
var _pitch := 0.0               # 俯仰角(弧度)
var _mouse_delta := Vector2.ZERO
var _pos := Vector3.ZERO
var _arm_len := -1.0
var _last_ball_pos := Vector3.ZERO
var _probe := SphereShape3D.new()

@onready var _cam: Camera3D = $Camera3D

func _ready() -> void:
	_ball = get_node_or_null(ball_path)
	_cam.fov = fov
	_probe.radius = collide_margin
	_pitch = deg_to_rad(default_pitch_deg)
	if not _is_headless():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _ball:
		_ball.wrapped.connect(_on_wrapped)
		_pos = _ball.global_position
		_last_ball_pos = _pos
		_up = -_ball.gravity_dir
		# 初始前向量:球的初始朝向投影到切平面
		var h: Vector3 = _ball.heading - _up * _ball.heading.dot(_up)
		_fwd = h.normalized() if h.length_squared() > 1e-4 else _perp(_up)

func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mouse_delta += (event as InputEventMouseMotion).relative
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if not _is_headless():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and (event as InputEventKey).pressed \
			and (event as InputEventKey).keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _on_wrapped(off: Vector3) -> void:
	_pos += off
	_last_ball_pos += off
	global_position += off
	call_deferred("reset_physics_interpolation")
	_cam.call_deferred("reset_physics_interpolation")

func _physics_process(dt: float) -> void:
	if _ball == null:
		return
	_cam.fov = fov
	_probe.radius = collide_margin

	var bp: Vector3 = _ball.global_position
	var jumped := bp.distance_to(_last_ball_pos) > 8.0
	_last_ball_pos = bp
	_pos = bp

	# 1) up 平滑追 -gravity_dir;把 _fwd 随 up 的旋转平行输运,保持 yaw 连续
	var target_up: Vector3 = -_ball.gravity_dir
	var new_up := _up
	if jumped:
		new_up = target_up
	else:
		var ang := _up.angle_to(target_up)
		if ang > 1e-5:
			var t: float = minf(1.0, deg_to_rad(up_rot_speed_deg) * dt / ang)
			new_up = _up.slerp(target_up, t)
	if _up.dot(new_up) < 0.999999 and _up.cross(new_up).length_squared() > 1e-12:
		_fwd = (Quaternion(_up, new_up) * _fwd)
	_up = new_up.normalized()
	# 重新正交化;若前向量与新 up 共线(正对墙撞面翻转的退化),用球运动方向兜底,防构图崩溃
	var f_proj := _fwd - _up * _fwd.dot(_up)
	if f_proj.length_squared() < 1e-5:
		f_proj = _ball.heading - _up * _ball.heading.dot(_up)
		if f_proj.length_squared() < 1e-5:
			f_proj = _perp(_up)
	_fwd = f_proj.normalized()

	# 2) 应用鼠标:yaw 绕 up 转 _fwd,pitch 累积(钳制)
	var yaw := deg_to_rad(-_mouse_delta.x * mouse_sensitivity)
	var pitch_d := deg_to_rad(_mouse_delta.y * mouse_sensitivity) * (1.0 if invert_y else -1.0)
	_mouse_delta = Vector2.ZERO
	_fwd = _fwd.rotated(_up, yaw).normalized()
	_pitch = clampf(_pitch + pitch_d, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))

	# 3) 注入球的移动基:相机水平前方/右方(供 WASD 相对移动)
	var right := _up.cross(_fwd).normalized()
	_ball.cam_fwd = _fwd
	_ball.cam_right = right

	# 4) 机位:焦点在球(略抬),相机沿 -_fwd 后撤 + 按 pitch 抬升,看向焦点
	var focus := bp + _up * aim_up
	var boom := (-_fwd * cos(_pitch) + _up * sin(_pitch)) * distance
	var want_len := minf(_cast_boom(focus, boom), distance)
	if _arm_len < 0.0 or jumped or want_len < _arm_len:
		_arm_len = want_len
	else:
		_arm_len = minf(_arm_len + recover_speed * dt, want_len)
	global_position = _pos
	_cam.global_position = focus + boom.normalized() * _arm_len
	_cam.look_at(focus, _up)

## 球形扫掠焦点→机位,返回安全臂长(带 margin,永不穿几何)
func _cast_boom(from: Vector3, boom: Vector3) -> float:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _probe
	params.transform = Transform3D(Basis(), from)
	params.motion = boom
	params.collision_mask = 1
	var res := get_world_3d().direct_space_state.cast_motion(params)
	var frac: float = res[0] if res.size() > 0 else 1.0
	return boom.length() * frac

static func _perp(u: Vector3) -> Vector3:
	var a := Vector3.FORWARD if absf(u.z) < 0.9 else Vector3.RIGHT
	return u.cross(a).cross(u).normalized()
