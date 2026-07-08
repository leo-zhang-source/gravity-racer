extends SceneTree
## 修复计划7.0 · T1/T2/T3 有头录帧:慢速过 FilletB(R3.0)——看相机是否平滑跟随(不咔顿)
## + 弧面着色是否平滑(T3 smooth_faces,无可辨认棱线)。用法: <Godot> --path . -s test/_livecheck_arc.gd

const OUT_DIR := "/tmp/lc_arc"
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
	await _wait(0.8, false)
	# 慢速朝 WallB(+X)推,爬 R3.0 弧;慢速正是暴露"面片台阶咔顿"的工况
	ball.global_position = Vector3(16.5, 0.6, -9.0)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(1, 0, 0)
	ball.clear_surface_state()
	await _steps(30)
	var speed := 0.8
	var t0 := Engine.get_physics_frames()
	while (Engine.get_physics_frames() - t0) < 60 * 8:
		var up: Vector3 = -ball.gravity_dir
		var tang: Vector3 = Vector3(1, 0, 0)
		tang = tang - up * tang.dot(up)
		if tang.length() > 0.01:
			ball.linear_velocity = tang.normalized() * speed + up * ball.linear_velocity.dot(up)
		await physics_frame
		if (Engine.get_physics_frames() - t0) % 4 == 0:
			await process_frame
			root.get_texture().get_image().save_png("%s/f%03d.png" % [OUT_DIR, frame_idx])
			frame_idx += 1
		if ball.gravity_dir.dot(Vector3(1, 0, 0)) > 0.9:
			break
	print("LC_ARC: 帧=%d 末重力=%s" % [frame_idx, str(ball.gravity_dir.snappedf(0.01))])
	quit(0)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _wait(seconds: float, _cap: bool) -> void:
	await _steps(int(seconds * 60.0))
