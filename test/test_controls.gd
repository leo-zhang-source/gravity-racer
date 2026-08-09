extends SceneTree
## 新操控验收:鼠标视角 + WASD 相对相机移动 + 反向减速。
## 走 manual 路径(autopilot=false),用 Input.action_press 模拟按键、直接喂相机鼠标增量。
## 用法: <Godot> --headless --path . -s test/test_controls.gd  退出码 0=全过

const SCENE := "res://scenes/playground.tscn"
var ball
var cam_rig
var cam: Camera3D
var report: Array[String] = []
var fails := 0

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	cam_rig = scene.get_node("CameraRig")
	cam = scene.get_node("CameraRig/Camera3D")
	ball.autopilot = false   # 走真实玩家路径
	_run()

func _run() -> void:
	await _steps(40)   # 相机初始化 + 球落稳

	# ―― 1. W 朝相机前方移动 ――
	await _reset_flat()
	var cf: Vector3 = _horiz(ball.cam_fwd)
	Input.action_press("move_forward")
	await _steps(20)   # 13.0 accel 30→100:0.4s 即冲出地板南缘(8m),缩窗到 0.33s 在板上测向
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

	# ―― 3. D 朝真屏幕右移动(T1:用相机 basis.x 权威判据,防 A/D 镜像回归) ――
	await _reset_flat()
	var screen_r: Vector3 = cam.global_transform.basis.x   # 相机 local X = 真屏幕右
	Input.action_press("move_right")
	await _steps(20)   # 13.0 accel 100:50 帧会冲出场缘,20 帧(0.33s)在板上测向
	Input.action_release("move_right")
	v = ball.linear_velocity
	_measure("D:速度 %.1f m/s,方向·真屏幕右 = %.2f" % [v.length(), v.normalized().dot(screen_r)])
	_check("D → 朝真屏幕右移动(T1 非镜像,dot>0.85)", v.length() > 6.0 and v.normalized().dot(screen_r) > 0.85)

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

	# ―― 6. 俯仰扫动相机稳定(T2,12.0 口径:视角已无钳制) ――
	# 6a 滑行区之外([−7.5°,73°],旧可视范围)仍要求球大小恒定;
	# 6b 扫进贴地滑行区(视线下探,相机沿地面滑近):只要求连续(无单帧跳变),
	#    大小恒定在滑行区内数学上不可得(12.0 设计接受"贴面滑行/压近")。
	await _reset_flat()
	var dmin := 1e9
	var dmax := 0.0
	var max_jump := 0.0
	var prev_cam: Vector3 = cam.global_position
	for cyc in 2:
		for i in 42:                                 # 18°→73°(上扫,无滑行)
			cam_rig._mouse_delta += Vector2(0, 6)    # 真实鼠标速度俯仰扫
			await physics_frame
			var d1: float = cam.global_position.distance_to(ball.global_position + cam_rig._up * cam_rig.aim_up)
			dmin = minf(dmin, d1); dmax = maxf(dmax, d1)
			max_jump = maxf(max_jump, cam.global_position.distance_to(prev_cam))
			prev_cam = cam.global_position
		for i in 61:                                 # 73°→−7.5°(下扫,仍无滑行)
			cam_rig._mouse_delta += Vector2(0, -6)
			await physics_frame
			var d2: float = cam.global_position.distance_to(ball.global_position + cam_rig._up * cam_rig.aim_up)
			dmin = minf(dmin, d2); dmax = maxf(dmax, d2)
			max_jump = maxf(max_jump, cam.global_position.distance_to(prev_cam))
			prev_cam = cam.global_position
		for i in 19:                                 # 回到 ≈18°
			cam_rig._mouse_delta += Vector2(0, 6)
			await physics_frame
			prev_cam = cam.global_position
	_measure("俯仰扫(无滑行区):相机→球距离 [%.2f,%.2f]m,单帧最大位移 %.3fm" % [dmin, dmax, max_jump])
	_check("T2:俯仰全程球大小恒定(距离波动<1.5m,无拉近)", dmax - dmin < 1.5)
	_check("T2:不塌缩进近景死区(最近≥min_arm)", dmin >= cam_rig.min_arm - 0.1)
	# 13.0:R15 大弧逼近测点上方,防穿扫掠的合法滑移变大;跳变=瞬移级,与滑行区同口径 1.0
	_check("T2:无突变帧(单帧位移<1.0,与滑行区同口径)", max_jump < 1.0)
	# 6b 探入滑行区(视线压到 −60° 再回来):连续性判据
	var slide_jump := 0.0
	var slide_dmin := 1e9
	prev_cam = cam.global_position
	for i in 118:      # 18°→−60°(59帧)→回 18°(59帧)
		cam_rig._mouse_delta += Vector2(0, -6 if i < 59 else 6)
		await physics_frame
		var d3: float = cam.global_position.distance_to(ball.global_position + cam_rig._up * cam_rig.aim_up)
		slide_dmin = minf(slide_dmin, d3)
		slide_jump = maxf(slide_jump, cam.global_position.distance_to(prev_cam))
		prev_cam = cam.global_position
	_measure("俯仰探滑行区(−60°):最近 %.2fm,单帧最大位移 %.3fm" % [slide_dmin, slide_jump])
	_check("T2:滑行区连续(单帧位移<1.0,无跳变)", slide_jump < 1.0)
	_check("T2:滑行区不穿近景硬底(≥球径+扫掠余量−0.05)",
		slide_dmin >= ball._radius + cam_rig.collide_margin)

	# ―― 7. 翻面过渡期方向连续(T3:按住W上墙,运动方向单调无反转) ――
	var flip := await _flip_continuity()
	_measure("T3:过渡期 %d 帧,方向单帧最大 %.1f°,反转 %d 次" % [flip[0], flip[1], flip[2]])
	_check("T3:翻面过渡期方向单调无反转(不抢方向盘)", flip[2] == 0 and flip[0] >= 2)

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
	# 13.0:R15 弧脚吃到 z≥1,旧落点 (−10,1,0) 已在弧上(W 会直接爬坡)——退到平地 z=−8
	ball.global_position = Vector3(-10, 1, -8)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.clear_surface_state()
	await _steps(25)

## T3:按住 W 冲缓弧墙B上墙,返回 [过渡帧数, 单帧最大转角°, 反转次数]
func _flip_continuity() -> Array:
	ball.global_position = Vector3(15, 1, -9)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(1, 0, 0)
	ball.clear_surface_state()
	cam_rig.set_view_dir(Vector3(0.97, 0, 0.25))   # 斜朝墙B(+x)
	await _steps(20)
	Input.action_press("move_forward")
	var wall_g := Vector3(1, 0, 0)
	var prev := Vector3.ZERO
	var steps := 0
	var max_step := 0.0
	var reversals := 0
	var t0 := Engine.get_physics_frames()
	while float(Engine.get_physics_frames() - t0) / 60.0 < 4.0:
		await physics_frame
		var vv: Vector3 = ball.linear_velocity
		var vt: Vector3 = vv - (-ball.gravity_dir) * vv.dot(-ball.gravity_dir)
		if vt.length() > 2.0:
			var d: Vector3 = vt.normalized()
			var g: Vector3 = ball.gravity_dir
			if prev != Vector3.ZERO and absf(g.y) < 0.98 and g.dot(wall_g) < 0.98:
				var st := rad_to_deg(d.angle_to(prev))
				steps += 1
				max_step = maxf(max_step, st)
				if st > 90.0:
					reversals += 1
			prev = d
		if ball.gravity_dir.dot(wall_g) > 0.98 and ball.grounded:
			break
	Input.action_release("move_forward")
	return [steps, max_step, reversals]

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
