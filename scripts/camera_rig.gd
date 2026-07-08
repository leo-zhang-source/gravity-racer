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
@export var pitch_min_deg := -20.0      ## 俯仰下限(往上看);配合贴地滑行,太低会贴地板
@export var pitch_max_deg := 78.0       ## 俯仰上限(往下俯看球顶)
@export var default_pitch_deg := 18.0   ## 初始俯仰(略高于球)

@export_group("构图")
@export var distance := 7.0             ## 相机到球距离
@export var aim_up := 1.0               ## 视线焦点在球上方偏移(球在画面高度)
@export var fov := 75.0
@export var up_rot_speed_deg := 225.0   ## up 追重力角速度 °/s 上限(大角度;90°翻面≈0.4s;防眩晕核心)
## 修复计划7.0 · T2:up 追重力从"恒速"改"角度成比例阻尼"——大角度封顶 up_rot_speed_deg
## (翻面 0.4s 不回归),小角度按比例衰减(消"单帧完成小跳变"的硬感,给 T1 后残余微步进上保险)。
@export var up_damp_rate := 40.0        ## 比例阻尼增益 /s(越大越接近原恒速、追得越快)
@export var up_rot_min_deg := 45.0      ## up 追重力角速度下限 °/s(防小角度指数拖尾;调小=更柔但收尾慢)

@export_group("遮挡")
@export var collide_margin := 0.35      ## 吊臂扫掠球半径(相机永不穿几何)
@export var recover_speed := 6.0        ## 遮挡解除后臂长恢复速度 m/s
@export var min_arm := 2.5              ## 臂长下限:任何情况相机不进球的近景死区(防"卡死")
@export var ground_clearance := 0.5     ## 相机离行驶面最小净高:低于则沿面滑高(不钻地板/不拉近)

var _ball
var _up := Vector3.UP           # 平滑追 -gravity_dir 的相机上方向
var _fwd := Vector3.FORWARD     # 世界前向量(⊥_up),承载 yaw;重力翻转时随 _up 平行输运
var _pitch := 0.0               # 俯仰角(弧度)
var _mouse_delta := Vector2.ZERO
var _pos := Vector3.ZERO
var _arm_len := -1.0
var _last_ball_pos := Vector3.ZERO
var _probe := SphereShape3D.new()
var _ball_radius := 0.5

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
		_ball_radius = _ball.get("_radius") if _ball.get("_radius") != null else 0.5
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
			# 修复计划7.0 · T2:角速度 = 角度成比例(阻尼),封顶 up_rot_speed_deg、下限 up_rot_min_deg。
			# 大角度→封顶(90°翻面≈0.4s 不回归);小角度→比例衰减(柔),下限防指数拖尾过长。
			var omega := clampf(up_damp_rate * ang,
				deg_to_rad(up_rot_min_deg), deg_to_rad(up_rot_speed_deg))
			var t: float = minf(1.0, omega * dt / ang)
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
	# 鼠标上滑(relative.y<0)→ 视角向上(pitch 减小,相机降到球后下方、镜头上仰);下滑反之
	var pitch_d := deg_to_rad(_mouse_delta.y * mouse_sensitivity) * (-1.0 if invert_y else 1.0)
	_mouse_delta = Vector2.ZERO
	_fwd = _fwd.rotated(_up, yaw).normalized()
	_pitch = clampf(_pitch + pitch_d, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))

	# 3) 注入球的移动基:相机屏幕前方/右方/上方(供 WASD 相对移动 + T3 平行输运)
	# ⚠️ 屏幕右 = _fwd.cross(_up)(实测 = 相机 basis.x);_up.cross(_fwd) 是屏幕左(T1 镜像bug)
	var right := _fwd.cross(_up).normalized()
	_ball.cam_fwd = _fwd
	_ball.cam_right = right
	_ball.cam_up = _up

	# 4) 机位:焦点在球(略抬),相机沿 -_fwd 后撤 + 按 pitch 抬升,看向焦点。
	# ⚠️ 顺序关键(T2):先贴地滑行把理想机位抬到行驶面净高之上(抬头看时不钻地板),
	# 再沿"焦点→抬高后机位"的视线扫掠遮挡——这样脚下地面不在视线上、不会误压臂长
	# (否则相机往斜下后撤射到地面→臂长被压短→拉近/塌缩,正是 T2 症状)。
	var focus := bp + _up * aim_up
	var boom_dir := (-_fwd * cos(_pitch) + _up * sin(_pitch)).normalized()
	var ideal := focus + boom_dir * distance
	# 贴地滑行:理想机位沿 up 不得低于(行驶面 + 净高)
	var floor_plane_h := (bp - _up * _ball_radius).dot(_up) + ground_clearance
	var below := floor_plane_h - ideal.dot(_up)
	if below > 0.0:
		ideal += _up * below
	# 视线遮挡扫掠(排除球自身):只在焦点↔机位间真有几何时压短,带臂长下限防近景死区
	var to_cam := ideal - focus
	var target_len := clampf(_cast_boom(focus, to_cam), min_arm, to_cam.length())
	if _arm_len < 0.0 or jumped or target_len < _arm_len:
		_arm_len = target_len
	else:
		_arm_len = minf(_arm_len + recover_speed * dt, target_len)
	global_position = _pos
	_cam.global_position = focus + to_cam.normalized() * _arm_len
	_cam.look_at(focus, _up)

## 球形扫掠焦点→机位,返回安全臂长(排除球自身,只在视线被几何挡时压短)
func _cast_boom(from: Vector3, boom: Vector3) -> float:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _probe
	params.transform = Transform3D(Basis(), from)
	params.motion = boom
	params.collision_mask = 1
	params.exclude = [_ball.get_rid()] if _ball else []
	var res := get_world_3d().direct_space_state.cast_motion(params)
	var frac: float = res[0] if res.size() > 0 else 1.0
	return boom.length() * frac

static func _perp(u: Vector3) -> Vector3:
	var a := Vector3.FORWARD if absf(u.z) < 0.9 else Vector3.RIGHT
	return u.cross(a).cross(u).normalized()
