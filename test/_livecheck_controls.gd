extends SceneTree
## 有头录制:新操控(鼠标视角+WASD相对移动)的视觉验收。
## 模拟:朝相机前方W前进→中途转视角(喂鼠标增量)→撞墙A翻面(看相机up是否平滑跟随)。
## 用法: <Godot> --path . -s test/_livecheck_controls.gd(不加 --headless)

const OUT_DIR := "/tmp/lc_ctrl"
var ball
var cam_rig
var frame_idx := 0

func _initialize() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	cam_rig = scene.get_node("CameraRig")
	ball.autopilot = false
	_run()

func _run() -> void:
	await _wait(0.6, false)
	# 平地中央起步,相机朝东偏北(斜向,避免正对墙的退化)
	ball.global_position = Vector3(-16, 1, 2)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(1, 0, 0)
	ball.clear_surface_state()
	cam_rig.set_view_dir(Vector3(0.7, 0, -0.7))
	await _wait(0.3, false)

	# 段1:平地 W 前进 + 中途转视角(轨道相机),看球跟相机方向走
	Input.action_press("move_forward")
	await _wait(0.7, true)
	cam_rig._mouse_delta += Vector2(700, 0)    # 向右大幅转视角
	await _wait(0.8, true)
	Input.action_release("move_forward")
	# 段2:俯仰扫动(12.0 后无钳制:此扫幅真过极点,视觉上应连续翻转、无单帧跳变/翻滚;
	# 过极点积累的滚转随后被回正弹簧扶平)。逐帧喂增量、每 3 帧截 1 帧(旧写法 0.033s 的
	# _wait 撞不上 6 帧采样步长,段2 实际 0 帧记录——12.0 修复)
	for k in 96:
		cam_rig._mouse_delta += Vector2(0, 22 if k < 36 else -22)   # 下扫 174° 过底,再上扫 290° 过顶
		await physics_frame
		if k % 3 == 0:
			await process_frame
			root.get_texture().get_image().save_png("%s/f%03d.png" % [OUT_DIR, frame_idx])
			frame_idx += 1
	await _wait(1.5, true)   # 松手:回正弹簧扶平地平线(录下收敛过程)
	# 段3:斜撞墙B翻面(T3方向 + 相机up平滑跟随)
	ball.global_position = Vector3(15, 1, -9)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.clear_surface_state()
	cam_rig.set_view_dir(Vector3(0.95, 0, 0.3))   # 斜朝墙B(+x 偏北)
	await _wait(0.2, false)
	Input.action_press("move_forward")
	await _wait(2.4, true)                       # 冲墙B、翻面上墙
	Input.action_release("move_forward")
	await _wait(0.6, true)
	quit(0)

func _wait(seconds: float, capture: bool) -> void:
	var target := Engine.get_physics_frames() + int(seconds * 60.0)
	var i := 0
	while Engine.get_physics_frames() < target:
		await physics_frame
		i += 1
		if capture and i % 6 == 0:
			await process_frame
			root.get_texture().get_image().save_png("%s/f%03d.png" % [OUT_DIR, frame_idx])
			frame_idx += 1
