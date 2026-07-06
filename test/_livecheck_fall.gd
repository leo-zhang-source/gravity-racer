extends SceneTree
## T5 视觉录制:球掉出边缘,录整段跨单元下坠(~3.2s),验证"纵深常驻感"——
## 目标世界副本从离面第一帧起持续可见、由小变大直到落地,无"突然出现"帧。
## 用法: <Godot> --path . -s test/_livecheck_fall.gd(有头,不加 --headless)

const OUT_DIR := "/tmp/lc_fall"

var ball
var frame_idx := 0

func _initialize() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _wait(0.6, false)   # 首帧渲染未就绪
	# 直接把球放到西缘外、给向下初速,拍纯下坠段(不含开车到边缘的过程)
	ball.global_position = Vector3(-27, 0.5, 0)   # 已在场地x外(缝隙上方)
	ball.linear_velocity = Vector3(-2, -3, 0)     # 略带向外+向下,立即进入下坠
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(-1, 0, 0)
	ball.clear_surface_state()
	ball.airborne_time = 1.0                       # 视作已离面(跳过前摇)
	await _wait(4.0, true)                          # 下坠全程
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
