extends SceneTree
## 改进计划13.0 任务3:速度闸门标定——初速 40/55/65/72/78 m/s ×5 冲过 P1 圆缘,
## 记录 抓回/逃逸;两尺度都测(1× 金标准 = 计划构思尺度;×10 = 实际地图)。
## 验收:闸门单调、翻转区宽 ≤10 m/s、中心落 0.85–0.95×max_speed(68–76)——
## 落不进 0.6–0.95× 两轮标定即触发计划杀标准(回设计队列三选一)。
## 用法: <Godot> --headless --path . -s test/_calibrate_gate13.gd

# 1× 小带逃逸门极低、×10 大叶围 detach(~29)+场逃逸(~54)两级——加密两头
const SPEEDS := [64.0, 80.0]
const RUNS := 10

var ball
var skel: Node3D
var report: Array[String] = []

func _initialize() -> void:
	Engine.time_scale = 1.0
	_run()

func _run() -> void:
	# 三通道:①旧参数基线(任务1 M3 补测)②13.0 起调 ③计划阶梯第二档
	# 第二轮(据首轮数据):×10 上闸门由 detach 门(卷缘上界)+B 场收口共同决定;
	# A=25 定值下扫 B 找中心落 68–76 的档
	# 任务5 终验代理:≤0.8×max(64)10 次全抓回;全速(80)10 次 ≥9 逃逸
	var passes := [
		{"name": "终值确认", "A": 25.0, "B": 55.0, "range": 12.0},
	]
	for pass_cfg in passes:
		for scale in [10.0]:
			var scene: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
			skel = scene.get_node("Skeleton")
			skel.set("wave_enabled", false)
			skel.set("model_scale", scale)
			skel.set("curl_scale", 1.0 if scale == 1.0 else 0.75)
			root.add_child(scene)
			ball = scene.get_node("Ball")
			ball.autopilot = true
			ball.mag_contact_accel = pass_cfg["A"]
			ball.mag_field_accel = pass_cfg["B"]
			ball.mag_field_range = pass_cfg["range"]
			await _steps(20)
			var hdr := "%s @%.0f×(A=%.0f B=%.0f/%.0fm)" % [
				pass_cfg["name"], scale, ball.mag_contact_accel, ball.mag_field_accel, ball.mag_field_range]
			print("\n===== 闸门标定 " + hdr + " =====")
			report.append("== " + hdr + " ==")
			await _calibrate(scale)
			scene.queue_free()
			await _steps(5)
	print("\n===== 闸门标定汇总 =====")
	for l in report:
		print(l)
	quit(0)

func _calibrate(scale: float) -> void:
	var p1: Node3D = (skel.get("part_bodies") as Array)[1]
	var rings: Array = p1.get("rings")
	var rim_r: float = p1.get("rim_r")
	var core_half: float = p1.get("core_half")
	var ring0 := rings[0] as PackedVector2Array
	var bi := 0
	var best := 0.0
	for i in ring0.size():
		var l := (ring0[(i + 1) % ring0.size()] - ring0[i]).length()
		if l > best:
			best = l
			bi = i
	var a2 := ring0[bi]
	var b2 := ring0[(bi + 1) % ring0.size()]
	var mid := (a2 + b2) * 0.5
	var t2 := (b2 - a2).normalized()
	var m2 := Vector2(t2.y, -t2.x)
	var xf: Transform3D = p1.global_transform
	var h := core_half + rim_r
	var inboard := mid - m2 * (1.0 * scale)
	var cand_top := xf * Vector3(inboard.x, inboard.y, h + 0.52)
	var cand_bot := xf * Vector3(inboard.x, inboard.y, -h - 0.52)
	var start: Vector3 = cand_top if cand_top.y > cand_bot.y else cand_bot
	var top_n: Vector3 = p1.call("get_analytic_normal", start)
	var edge_dir := (xf.basis * Vector3(m2.x, m2.y, 0)).normalized()

	var flip_lo := INF     # 最低逃逸速度
	var flip_hi := 0.0     # 最高抓回速度
	var monotone := true
	var escaped_any := false
	for v in SPEEDS:
		var outs: Array[String] = []
		var esc := 0
		for i in RUNS:
			var out := await _edge_run(p1, start, edge_dir, top_n, v, scale)
			outs.append(out)
			if out == "逃逸":
				esc += 1
		var line := "v=%2.0f: %s(逃逸 %d/%d)" % [v, " ".join(outs), esc, RUNS]
		print("  · " + line)
		report.append("· " + line)
		if esc >= 3:
			escaped_any = true
			flip_lo = minf(flip_lo, v)
		else:
			if escaped_any:
				monotone = false
			flip_hi = maxf(flip_hi, v)
	var center := (flip_hi + flip_lo) / 2.0 if escaped_any else INF
	var line2 := "抓回上界=%.0f 逃逸下界=%s 翻转区宽=%s 中心=%s(目标 68–76;0.6–0.95×max=48–76)单调=%s" % [
		flip_hi, ("%.0f" % flip_lo) if escaped_any else "未逃逸",
		("%.0f" % (flip_lo - flip_hi)) if escaped_any else "—",
		("%.0f" % center) if escaped_any else "—", str(monotone)]
	print("  · " + line2)
	report.append("· " + line2)

## 单次冲缘:速度直射(缘距仅 1×scale m,凸判/冻结/B 场在离缘后接管)
func _edge_run(p1: Node3D, start: Vector3, dir: Vector3, top_n: Vector3, v: float, scale: float) -> String:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = start
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = -top_n
	ball.heading = dir
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(30)
	ball.linear_velocity = dir * v
	var left := false
	var near_acc := 0   # 离开后仍在"近场悬游/贴走"的累计帧(=被抓状态)
	var prev_d := 0.0
	var recede := 0     # 连续退行帧
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 12:
		await physics_frame
		var d: float = ((p1.global_transform.affine_inverse() * ball.global_position) as Vector3).length()
		if not left:
			if ball.airborne_time > 0.25:
				left = true
				prev_d = d
			elif Engine.get_physics_frames() - t0 > 60 * 4:
				return "卷缘(未离)"   # 低于脱离速度:贴缘卷行不离面 = 强抓回档
			continue
		# 抓回 = 贴回本叶(grounded,含射线维持帧)或近场悬游累计 1.5s(被 B 场圈住绕体)
		if ball.grounded and d < 120.0 * scale:
			near_acc += 3
		elif d < 60.0 * scale + ball.mag_field_range * 2.0:
			near_acc += 1
		if near_acc >= 90:
			return "抓回"
		if ball.grounded and ball.get_colliding_bodies().size() > 0 \
				and not ball.get_colliding_bodies().has(p1):
			return "落他处"
		# 逃逸 = 持续退行 2s 且离体 > 60m+2×射程(小带)/300m(大叶)
		recede = recede + 1 if d > prev_d - 0.01 else 0
		prev_d = d
		if recede >= 120 and d > (60.0 if scale < 5.0 else 300.0) + ball.mag_field_range * 2.0:
			return "逃逸"
	return "超时"

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame
