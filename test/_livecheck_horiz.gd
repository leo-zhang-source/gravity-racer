extends SceneTree
## 修复计划6.0 视觉验收:球以恒定水平速度沿 +X 连续穿越多个 X 单元边界(回环),录帧看
## 水平副本是否"渐显"(从雾里长出来)而非旧行为"100% 不透明一帧弹出"。
## 为隔离水平信号:本测把 g_strength 置 0,球在恒高度纯水平飞掠(不掺竖直坠落)。
## 用法: <Godot> --path . -s test/_livecheck_horiz.gd(有头,不加 --headless)

const OUT_DIR := "/tmp/lc_horiz"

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
	await _wait(0.8, false)   # 首帧渲染未就绪;此时 WorldWrap._setup 已用真 g 算好 U
	ball.g_strength = 0.0     # 设完 U 之后再关重力:纯水平飞掠,隔离"水平穿越"这一个变量
	# 抬到所有几何之上(墙高 y≤10,取 y=20 净空俯瞰),给纯 +X 高速平掠——
	# 相机俯瞰地面副本阵列,干净地看"水平副本随距离渐显 vs 一帧弹出",不掺近距墙面糊屏。
	ball.global_position = Vector3(-30, 20, 0)
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(1, 0, 0)
	ball.clear_surface_state()
	ball.airborne_time = 1.0
	ball.auto_throttle = 1.0
	ball.linear_velocity = Vector3(40, 0, 0)   # 40 m/s ⇒ 每 U(94.5m)约 2.4s 回环一次
	await _wait(7.0, true)                       # 覆盖 ~3 次 X 回环
	print("LC_HORIZ: X回环次数=%d 末位置=%s" % [ball.wrap_count, str(ball.global_position.snappedf(0.1))])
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
