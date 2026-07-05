extends SceneTree
## live-check 录帧:有头运行(不要 --headless!),自动驾驶跑两段路线,逐帧存 PNG。
## 段1:撞墙A内折角翻面 → 爬墙 → 顶棱飞出 → 循环空间落回
## 段2:中速冲沟壑 → 坠落穿垂直回环 → 落对面地面
## 用法: <Godot可执行文件> --path . -s test/_livecheck.gd

const OUT_DIR := "/tmp/lc_frames"

var ball
var frame_idx := 0

func _initialize() -> void:
	# 录帧用窗口化(项目默认全屏,帧太大)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _wait(0.5, false)   # 首帧渲染未就绪会全黑,先空转丢弃
	_place(Vector3(-14, 1, -4), Vector3(0, 0, 1))
	ball.auto_throttle = 1.0
	await _wait(5.5, true)

	_place(Vector3(-1, 1, 0), Vector3(1, 0, 0))
	ball.auto_throttle = 1.0
	await _wait(2.0, true)
	ball.auto_throttle = 0.0
	await _wait(2.0, true)
	quit(0)

func _place(pos: Vector3, head: Vector3) -> void:
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = head

func _wait(seconds: float, capture: bool) -> void:
	var ticks := int(seconds * 60.0)
	for i in ticks:
		await physics_frame
		if capture and i % 6 == 0:
			await process_frame   # 等本帧画完再取纹理
			var img := root.get_texture().get_image()
			img.save_png("%s/f%03d.png" % [OUT_DIR, frame_idx])
			frame_idx += 1
