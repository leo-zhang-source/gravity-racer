extends SceneTree
## 修复计划7.0 · T2 验收:相机 up 对 90° 重力阶跃的响应时长(须仍 0.35–0.45s,P0 翻面不回归)。
## 球悬空(重力冻结),把 gravity_dir 从 -Y 阶跃到 +Z,量 rig._up 转到位(<2°)的时长。
## 用法: <Godot> --headless --path . -s test/_trace_flip.gd

var ball
var rig

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	rig = scene.get_node("CameraRig")
	ball.autopilot = true
	ball.auto_throttle = 0.0
	_run()

func _run() -> void:
	# 悬空高处,重力向下,让相机 up 稳定到 +Y
	ball.global_position = Vector3(0, 60, 0)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.clear_surface_state()
	await _steps(40)
	var up0: Vector3 = rig._up
	print("阶跃前 rig._up=%s (期望≈+Y)" % str(up0.snappedf(0.01)))

	# 90° 阶跃:重力 -Y → +Z,目标 up = -Z
	var target_up := Vector3(0, 0, -1)
	ball.gravity_dir = Vector3(0, 0, 1)
	var t0 := Engine.get_physics_frames()
	var reach := -1.0
	var reach90 := -1.0
	while (Engine.get_physics_frames() - t0) < 60 * 2:
		ball.linear_velocity = Vector3.ZERO   # 保持悬空不触发 jumped 抓拍
		ball.gravity_dir = Vector3(0, 0, 1)    # 悬空 _integrate_forces 不改,双保险
		await physics_frame
		var ang := rad_to_deg(rig._up.angle_to(target_up))
		var t := float(Engine.get_physics_frames() - t0) / 60.0
		if reach90 < 0.0 and ang <= 9.0:   # 到 90% 行程(转过 81°)
			reach90 = t
		if ang <= 2.0:
			reach = t
			break
	print("========= 修复计划7.0 · T2 相机 90° 翻面响应 =========")
	print("到位(<2°)时长 = %s" % ("%.3fs" % reach if reach >= 0 else ">2s(未到位!)"))
	print("到 90%% 行程(转过81°)时长 = %.3fs" % reach90)
	var ok := reach >= 0.0 and reach >= 0.30 and reach <= 0.50
	print("末 rig._up=%s" % str(rig._up.snappedf(0.01)))
	print("========= 结果: %s (目标带 0.35–0.45s,容差 0.30–0.50) ========="
		% ("PASS ✅" if ok else "FAIL ❌"))
	quit(0 if ok else 1)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame
