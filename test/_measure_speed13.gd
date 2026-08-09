extends SceneTree
## 改进计划13.0 任务1:80 m/s 速度域基准测量(吸附参数=现值 A12.5/B40/10m,测完才动)。
## 产出基准表(打印 + docs/速度域基准13.0.md)。用法:
##   <Godot> --headless --path . -s test/_measure_speed13.gd
## 说明:M2/M3 在骨架图(×10、卷曲0.75)上冻结行波测——固定位形保证 5 次采样可比
## (计划"不过怎么办":测量抖动大→固定物理步重放);M1/M5 在游乐场。

const DOWN := Vector3.DOWN
var report: Array[String] = []
var lines: Array[String] = []   # markdown 输出

func _initialize() -> void:
	Engine.time_scale = 1.0
	_run()

func _run() -> void:
	lines.append("# 速度域基准 13.0(任务1,%s)" % Time.get_datetime_string_from_system())
	lines.append("吸附现值:A=12.5 B=40/10m freeze=0.3s;驱动 accel=100 max_speed=80 terminal=45\n")

	# ================= M1/M5 · 游乐场 =================
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	var ball = scene.get_node("Ball")
	ball.autopilot = true
	await _steps(30)

	# M1 平地冲刺稳态(沿 +X @ z=2 净车道:避开墙A(z17)/墙B(z-16..-2)/台阶(z6..14)/梁(z-11.5..-8.5);
	# 沟壑 x4..14 高速飞跃,回环 x±24 无缝续跑;首跑丢弃)
	var m1: Array[float] = []
	var runs_done := 0
	var attempts := 0
	while runs_done < 6 and attempts < 12:
		attempts += 1
		await _place(ball, Vector3(-20, 0.6, 2), Vector3(1, 0, 0))
		ball.auto_throttle = 1.0
		var bad := false
		await _steps(9 * 60)
		var acc := 0.0
		var n := 0
		for j in 3 * 60:
			await physics_frame
			if ball.global_position.y < -3.0:
				bad = true   # 掉进沟壑(过缝着陆姿态差),本轮作废重试
				break
			if ball.grounded:
				acc += ball.speed
				n += 1
		ball.auto_throttle = 0.0
		if bad or n < 60:
			continue
		runs_done += 1
		if runs_done > 1:
			m1.append(acc / n)
	_row("M1 平地冲刺稳态速度(仅计贴地帧)", m1, "m/s(9s 加速后取 3s 贴地均值×5)")

	# M5 样板梁挣脱阶梯(9.0 T4 新速度域重跑;B=40×10m → c=v_flip²/(B·range))
	var ladder: Array[String] = []
	var held_max := 0.0
	var esc_min := INF
	for v in [6.0, 8.0, 10.0, 12.0, 14.0, 16.0, 20.0, 25.0]:
		var out := await _beam_escape(ball, v)
		ladder.append("%.0f→%s" % [v, out])
		if out == "held":
			held_max = maxf(held_max, v)
		elif out == "escape":
			esc_min = minf(esc_min, v)
	var c_coef: float = esc_min * esc_min / (ball.mag_field_accel * ball.mag_field_range)
	_note("M5 样板梁挣脱阶梯: %s" % " ".join(ladder))
	_note("M5 贴住上界=%.0f 挣脱下界=%.0f → c=v²/(B·射程)=%.2f(计划经验 2–4 的实标)"
			% [held_max, esc_min, c_coef])

	scene.queue_free()
	await _steps(3)

	# ================= M2/M3/M4 · 骨架图(×10,冻结行波) =================
	var scene2: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	var skel: Node3D = scene2.get_node("Skeleton")
	skel.set("wave_enabled", false)
	root.add_child(scene2)
	var ball2 = scene2.get_node("Ball")
	ball2.autopilot = true
	await _steps(30)
	var bodies: Array = skel.get("part_bodies")
	var p1: PhysicsBody3D = bodies[1]

	# M2 叶片面上可达速度(P1,全油 12s,末 3s 均值;首跑丢弃)
	var sp: Array = skel.call("part_surface", 1, 0.65)
	var m2: Array[float] = []
	var edge_dir := _inplane_dir(skel, Vector3(0, 1, 0))   # 局部 +y 的世界向(叶面内)
	for i in 6:
		await _place(ball2, sp[0], edge_dir, -(sp[1] as Vector3))
		ball2.auto_throttle = 1.0
		await _steps(9 * 60)
		var acc := 0.0
		var n := 0
		for j in 3 * 60:
			await physics_frame
			acc += ball2.speed
			n += 1
		ball2.auto_throttle = 0.0
		if i > 0:
			m2.append(acc / n)
	_row("M2 叶片(P1)面上可达速度", m2, "m/s(9s 加速后取 3s 均值×5)")

	# M3 现参数叶缘逃逸(30/55/80 m/s ×5):从缘内 60m 处以目标速度冲缘
	var rim_t := _find_rim(skel, p1, sp[0], edge_dir)
	_note("M3 站点沿 %s 到叶缘距离 ≈ %.0f m(射线扫描)" % [str(edge_dir.snappedf(0.01)), rim_t])
	for v in [30.0, 55.0, 80.0]:
		var outcomes: Array[String] = []
		for i in 5:
			var start: Vector3 = (sp[0] as Vector3) + edge_dir * (rim_t - 60.0)
			await _place(ball2, start, edge_dir, -(sp[1] as Vector3))
			ball2.linear_velocity = edge_dir * v
			var out := await _edge_outcome(ball2, p1, v)
			outcomes.append(out)
		_note("M3 叶缘逃逸 v=%.0f: %s" % [v, " ".join(outcomes)])

	# M4 着陆冲击速度分布(落向 y=-2450 地面盘;高度 40/100/250/500/1000)
	var m4: Array[float] = []
	for h in [40.0, 100.0, 250.0, 500.0, 1000.0]:
		ball2.auto_throttle = 0.0
		ball2.global_position = Vector3(3000, -2450.0 + h, 0)   # 骨架外空域正上方
		ball2.linear_velocity = Vector3.ZERO
		ball2.angular_velocity = Vector3.ZERO
		ball2.gravity_dir = DOWN
		ball2.airborne_time = 0.1
		ball2.clear_surface_state()
		var impact := -1.0
		var t0 := Engine.get_physics_frames()
		while Engine.get_physics_frames() - t0 < 60 * 20:
			await physics_frame
			if ball2.get_colliding_bodies().size() > 0:
				impact = ball2.linear_velocity.length()
				# 记接触前一瞬的速度更准:接触帧速度已被解算器消化,取上一帧缓存
				impact = _prev_fall_speed
				break
			_prev_fall_speed = ball2.linear_velocity.length()
		m4.append(impact)
	_note("M4 着陆冲击速度(40/100/250/500/1000m 高度): %s m/s(终速上限 45 生效判据)"
			% str(m4.map(func(x): return "%.1f" % x)))

	_finish()

var _prev_fall_speed := 0.0

# ―――― 工具 ――――
## 叶面内方向:局部 dir 经 P1 位姿转世界,再投影到面切平面
func _inplane_dir(skel: Node3D, local_dir: Vector3) -> Vector3:
	var q: Quaternion = (skel.get("_last_q") as Array)[1]
	var n: Vector3 = ((skel.call("part_surface", 1, 0.0) as Array)[1] as Vector3)
	var d := (q * local_dir)
	d = d - n * d.dot(n)
	return d.normalized()

## 从站点沿 dir 步进投短射线,找材料边界距离
func _find_rim(skel: Node3D, body: PhysicsBody3D, from, dir: Vector3) -> float:
	var n: Vector3 = ((skel.call("part_surface", 1, 0.0) as Array)[1] as Vector3)
	var ss := (body as Node3D).get_world_3d().direct_space_state
	var t := 0.0
	while t < 1500.0:
		t += 25.0
		var p: Vector3 = (from as Vector3) + dir * t + n * 30.0
		var q := PhysicsRayQueryParameters3D.create(p, p - n * 120.0, 1)
		var hit := ss.intersect_ray(q)
		if hit.is_empty() or hit.collider != body:
			return t - 25.0
	return t

## 冲缘结局:抓回(5s 内重新贴回本叶)/逃逸(离叶 >150m 或落到别处)
func _edge_outcome(ball, blade: PhysicsBody3D, _v: float) -> String:
	var left := false
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 14:
		await physics_frame
		if not left:
			if ball.airborne_time > 0.35:
				left = true
			continue
		if ball.grounded and ball.get_colliding_bodies().size() > 0:
			return "抓回" if ball.get_colliding_bodies()[0] == blade else "落他处"
		var d: float = ((blade as Node3D).global_transform.affine_inverse() * ball.global_position).length()
		if d > 2500.0:
			return "逃逸"
	return "超时(未离缘)" if not left else "悬空超时"

func _beam_escape(ball, v_target: float) -> String:
	await _place(ball, Vector3(9, 0.6, -10.4), Vector3(0, 0, 1))
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 6:
		await physics_frame
		if ball.global_position.z >= -9.55:
			break
		if ball.grounded:
			var up: Vector3 = -ball.gravity_dir
			var v: Vector3 = ball.linear_velocity
			ball.linear_velocity = Vector3(0, 0, 1) * v_target + up * v.dot(up)
	var t1 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t1 < 60 * 2:
		await physics_frame
		if ball.airborne_time >= 0.25:
			return "escape"
		if ball.gravity_dir.dot(DOWN) < 0.5 and ball.get_colliding_bodies().size() > 0:
			return "held"
	return "timeout"

func _place(ball, pos, head: Vector3, g_dir: Vector3 = Vector3.DOWN) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = g_dir
	ball.heading = head
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(25)

func _row(name: String, vals: Array[float], unit: String) -> void:
	var mn := INF
	var mx := -INF
	var acc := 0.0
	for v in vals:
		mn = minf(mn, v)
		mx = maxf(mx, v)
		acc += v
	_note("%s: 均值 %.2f 极差 %.2f(%s)%s" % [name, acc / vals.size(), mx - mn, unit,
			" 样本=" + str(vals.map(func(x): return "%.1f" % x))])

func _note(s: String) -> void:
	print("  · " + s)
	lines.append("- " + s)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _finish() -> void:
	var f := FileAccess.open("res://docs/速度域基准13.0.md", FileAccess.WRITE)
	f.store_string("\n".join(lines) + "\n")
	f.close()
	print("== 基准表已写 docs/速度域基准13.0.md ==")
	quit(0)
