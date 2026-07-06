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
	cam_rig._fwd = Vector3(0.7, 0, -0.7)
	await _wait(0.3, false)

	# 段1:平地演示相对移动——W 前进 + 中途转视角(轨道相机),看球是否跟相机方向走
	Input.action_press("move_forward")
	await _wait(0.8, true)
	cam_rig._mouse_delta += Vector2(700, 0)    # 向右大幅转视角
	await _wait(1.0, true)
	Input.action_release("move_forward")
	# 段2:朝墙A方向前进撞墙翻面(斜向),看相机 up 平滑跟随不眩晕
	cam_rig._mouse_delta += Vector2(0, 0)
	ball.global_position = Vector3(-16, 1, 8)
	ball.linear_velocity = Vector3.ZERO
	ball.clear_surface_state()
	cam_rig._fwd = Vector3(0.3, 0, 0.95)       # 斜朝墙A(+z 偏东)
	await _wait(0.2, false)
	Input.action_press("move_forward")
	await _wait(2.4, true)                       # 冲墙A、翻面上墙
	Input.action_release("move_forward")
	await _wait(0.8, true)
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
