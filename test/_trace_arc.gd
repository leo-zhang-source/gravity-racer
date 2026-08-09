extends SceneTree
## 修复计划7.0 · T1 验收:慢速过 FilletA(13.0 起 R15),逐物理步记录 gravity_dir。
## 期望:相邻夹角 ≤0.5°/步(旧面片=台阶)、离下方角单调无回跳。
## 13.0 迁移:弧 R1.5→15(弧面起点 z=1),起点退到平地 z=-6;速度 0.5→2.5(R15 上
## 几何转率 2.5/15.5/60=0.15°/步,仍远低于 0.5° 验收线;0.5 m/s 走完 23.5m 弧要 47s)。
## 用法: <Godot> --headless --path . -s test/_trace_arc.gd

var ball

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	ball.auto_throttle = 0.0
	_run()

func _run() -> void:
	# 落在 FilletA 前的西地面,朝墙A(世界 +Z)
	ball.global_position = Vector3(-14, 0.6, -6.0)
	ball.linear_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(0, 0, 1)
	ball.clear_surface_state()
	await _steps(40)   # 落稳

	var speed := 2.5
	var prev: Vector3 = ball.gravity_dir
	var adj: Array = []              # 相邻步 gravity_dir 夹角(度)
	var from_down: Array = []        # 每步 离"下"角(度),验单调
	var big_jumps: Array = []        # >1° 的跳变(定位是入弧/出弧/弧中)
	var t0 := Engine.get_physics_frames()
	while (Engine.get_physics_frames() - t0) < 60 * 40:
		# 沿当前切平面朝 +Z 匀速进给(climbing 时 +Z 自然变成"沿墙上"),法向分量自由
		var up: Vector3 = -ball.gravity_dir
		var tang: Vector3 = Vector3(0, 0, 1)
		tang = tang - up * tang.dot(up)
		if tang.length() > 0.01:
			var v: Vector3 = ball.linear_velocity
			ball.linear_velocity = tang.normalized() * speed + up * v.dot(up)
		await physics_frame
		var g: Vector3 = ball.gravity_dir
		var fd := rad_to_deg(Vector3.DOWN.angle_to(g))
		var a := rad_to_deg(prev.angle_to(g))
		if a > 1e-4:
			adj.append(a)
			if a > 1.0:
				big_jumps.append("  ⚠ 步%d 离下角%.1f° 跳%.2f°  %s→%s  grd=%s spd=%.2f" % [
					from_down.size(), fd, a, str(prev.snappedf(0.01)), str(g.snappedf(0.01)),
					"√" if ball.grounded else "×", ball.speed])
		from_down.append(fd)
		prev = g
		if g.dot(Vector3(0, 0, 1)) > 0.98:   # 到墙面(重力≈+Z)即完成
			break

	# 统计
	var max_adj := 0.0
	var sum_adj := 0.0
	for a in adj:
		max_adj = maxf(max_adj, a)
		sum_adj += a
	var mean_adj := sum_adj / maxf(adj.size(), 1)
	# 单调性:离下角是否几乎不回跳(允许 <0.3° 噪声)
	var backtracks := 0
	var worst_back := 0.0
	for i in range(1, from_down.size()):
		var d: float = from_down[i - 1] - from_down[i]
		if d > 0.3:
			backtracks += 1
			worst_back = maxf(worst_back, d)
	var total_rot: float = from_down[from_down.size() - 1] if from_down.size() > 0 else 0.0

	print("========= 修复计划7.0 · T1 慢速过弧 trace =========")
	print("旋转步数=%d  总转过≈%.1f°  末重力=%s" % [adj.size(), total_rot, str(ball.gravity_dir.snappedf(0.01))])
	print("相邻夹角/步: 最大=%.3f°  均值=%.3f°  (旧面片理论 3.75°)" % [max_adj, mean_adj])
	print("单调性: 回跳(>0.3°)次数=%d  最大回跳=%.2f°" % [backtracks, worst_back])
	print("跳变(>1°)共 %d 处:" % big_jumps.size())
	for s in big_jumps:
		print(s)
	var ok := true
	ok = _check(ok, max_adj <= 0.5, "相邻夹角 ≤0.5°/步")
	ok = _check(ok, backtracks == 0, "离下角单调无回跳(>0.3°)")
	ok = _check(ok, total_rot > 30.0, "确实过了弧(转过 >30°,防没爬上去假绿)")
	print("========= 结果: %s =========" % ("PASS ✅" if ok else "FAIL ❌"))
	quit(0 if ok else 1)

func _check(prev: bool, cond: bool, label: String) -> bool:
	print("  [%s] %s" % ["✓" if cond else "✗", label])
	return prev and cond

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame
