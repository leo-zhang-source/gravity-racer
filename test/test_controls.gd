extends SceneTree
## 新操控验收:鼠标视角 + WASD 相对相机移动 + 反向减速。
## 走 manual 路径(autopilot=false),用 Input.action_press 模拟按键、直接喂相机鼠标增量。
## 用法: <Godot> --headless --path . -s test/test_controls.gd  退出码 0=全过

const SCENE := "res://scenes/playground.tscn"
var ball
var cam_rig
var report: Array[String] = []
var fails := 0

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	cam_rig = scene.get_node("CameraRig")
	ball.autopilot = false   # 走真实玩家路径
	_run()

func _run() -> void:
	await _steps(40)   # 相机初始化 + 球落稳

	# ―― 1. W 朝相机前方移动 ――
	await _reset_flat()
	var cf: Vector3 = _horiz(ball.cam_fwd)
	Input.action_press("move_forward")
	await _steps(60)
	Input.action_release("move_forward")
	var v: Vector3 = ball.linear_velocity
	var spd_w: float = v.length()
	_measure("W:速度 %.1f m/s,方向·相机前方 = %.2f" % [spd_w, v.normalized().dot(cf)])
	_check("W → 朝相机前方加速(速度>8)", spd_w > 8.0)
	_check("W → 运动方向对齐相机前方(dot>0.9)", v.normalized().dot(cf) > 0.9)

	# ―― 2. 反向键(S)减速 ――
	Input.action_press("move_back")
	await _steps(20)
	Input.action_release("move_back")
	var spd_after: float = ball.linear_velocity.length()
	_measure("按S 0.33s 后:速度 %.1f → %.1f m/s" % [spd_w, spd_after])
	_check("S(反向)→ 明显减速", spd_after < spd_w - 2.0)

	# ―― 3. D 朝相机右方移动 ――
	await _reset_flat()
	var cr: Vector3 = _horiz(ball.cam_right)
	Input.action_press("move_right")
	await _steps(50)
	Input.action_release("move_right")
	v = ball.linear_velocity
	_measure("D:速度 %.1f m/s,方向·相机右方 = %.2f" % [v.length(), v.normalized().dot(cr)])
	_check("D → 朝相机右方移动(dot>0.85)", v.length() > 6.0 and v.normalized().dot(cr) > 0.85)

	# ―― 4. 转视角后 W 跟着相机转(相对移动的本质) ――
	await _reset_flat()
	_look(600.0)          # 模拟鼠标大幅右转(yaw)
	await _steps(4)
	var cf2: Vector3 = _horiz(ball.cam_fwd)
	Input.action_press("move_forward")
	await _steps(50)
	Input.action_release("move_forward")
	v = ball.linear_velocity
	_measure("转视角后 W:相机前方转了 %.0f°,运动·新前方 = %.2f"
		% [rad_to_deg(cf.angle_to(cf2)), v.normalized().dot(cf2)])
	_check("转视角 → 相机前方确实改变(>30°)", cf.angle_to(cf2) > deg_to_rad(30.0))
	_check("转视角后 W → 朝新前方移动(dot>0.9)", v.normalized().dot(cf2) > 0.9)

	# ―― 5. 无输入滑行阻尼:最终停下 ――
	await _reset_flat()
	ball.linear_velocity = _horiz(ball.cam_fwd) * 10.0
	await _steps(180)     # 3s 无输入
	_measure("无输入滑行 3s:速度 %.2f m/s" % ball.linear_velocity.length())
	_check("无输入 → 阻尼让球最终基本停下(<2 m/s)", ball.linear_velocity.length() < 2.0)

	print("\n===== 操控验收结果 =====")
	for line in report:
		print(line)
	print("失败 %d 项" % fails)
	quit(1 if fails > 0 else 0)

func _reset_flat() -> void:
	Input.action_release("move_forward")
	Input.action_release("move_back")
	Input.action_release("move_left")
	Input.action_release("move_right")
	ball.global_position = Vector3(-10, 1, 0)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.clear_surface_state()
	await _steps(25)

## 直接喂相机鼠标增量(无头无真实鼠标),模拟看向
func _look(dx: float) -> void:
	cam_rig._mouse_delta += Vector2(dx, 0.0)

func _horiz(d: Vector3) -> Vector3:
	var up: Vector3 = -ball.gravity_dir
	return (d - up * d.dot(up)).normalized()

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
