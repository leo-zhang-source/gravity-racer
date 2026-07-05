extends SceneTree
## 无头冒烟测试:自动驾驶球跑六个场景,量化验证翻面/掉落/回环行为。
## 用法: <Godot可执行文件> --headless --path . -s test/headless_sim.gd
## 退出码 0=全过;非 0=有硬性失败。"·"开头的行是测量值(供参数日志)。
## ⚠️ 计时一律用 Engine.get_physics_frames()(time_scale>1 时 physics_frame
## 信号每渲染帧只发一次,但其间可能跑多个物理步,不能按信号数计时)。

const SCENE := "res://scenes/playground.tscn"

var ball
var report: Array[String] = []
var fails := 0

func _initialize() -> void:
	Engine.time_scale = 1.0   # 保持 1:1——time_scale>1 时观测到力被放大(≈×1.4),不可用于验证
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _steps(30)
	_check("回环单元已注入球", ball.wrap_half.x != INF)

	await _phase_flat()
	await _phase_flip_wall_a()
	await _phase_flip_wall_b()
	await _phase_gully()
	await _phase_south_edge()
	await _phase_step()

	print("\n===== 无头冒烟测试结果 =====")
	for line in report:
		print(line)
	print("失败 %d 项" % fails)
	quit(1 if fails > 0 else 0)

# ―― 场景 1:平地加速 ――
func _phase_flat() -> void:
	await _place(Vector3(-23, 1, -10), Vector3(1, 0, 0))
	ball.auto_throttle = 1.0
	var ok_ground := true
	for i in 3:
		await _steps(15)
		_measure("平地 t=%.2fs  x=%.1f y=%.2f  速度 %.1f  %s" % [
			(i + 1) * 0.25, ball.global_position.x, ball.global_position.y,
			ball.speed, "贴地" if ball.grounded else "离面!"])
		ok_ground = ok_ground and ball.grounded
	_check("平地:0.75s 内速度 >12 m/s", ball.speed > 12.0)
	_check("平地:全程贴地且重力向下", ok_ground and ball.gravity_dir.dot(Vector3.DOWN) > 0.99)
	ball.auto_throttle = 0.0

## 通用翻面测量:全油门驶向弧墙,直至重力≈new_gravity 且贴面;返回 [ok, 保持率, 弧前, 弧后]
func _flip_run(start: Vector3, head: Vector3, new_gravity: Vector3, timeout: float) -> Array:
	await _place(start, head)
	ball.trace.clear()
	ball.trace_enabled = true
	ball.auto_throttle = 1.0
	var v_before := 0.0
	var flipped := false
	var t0 := Engine.get_physics_frames()
	while _since(t0) < timeout:
		await physics_frame
		if ball.gravity_dir.dot(Vector3.DOWN) > 0.99:
			v_before = maxf(v_before, ball.speed)   # 地面段:记撞弧前峰值速度
		if ball.gravity_dir.dot(new_gravity) > 0.995 and ball.grounded:
			flipped = true   # 0.995:重力已完全转到新面,而非弧中途
			break
	ball.trace_enabled = false
	var retention: float = ball.speed / maxf(v_before, 0.01) if flipped else 0.0
	return [flipped, retention, v_before, ball.speed]

## 翻面失败或保持率过低时,把球的逐步遥测倒出来(只保留重力变化前后的窗口)
func _dump_trace(tag: String) -> void:
	var lines: Array = ball.trace
	var first_change := -1
	for i in lines.size():
		if not (lines[i] as String).contains("g=(0.0, -1.0, 0.0)"):
			first_change = i
			break
	if first_change < 0:
		return
	var lo: int = maxi(0, first_change - 3)
	var hi: int = mini(lines.size(), first_change + 14)
	for i in range(lo, hi):
		_measure("  [%s] %s" % [tag, lines[i]])

# ―― 场景 2:急弧翻面(墙A,R1.5)→ 爬墙 → 顶棱飞出 → 回环落回 ――
func _phase_flip_wall_a() -> void:
	var r: Array = await _flip_run(Vector3(-14, 1, -6), Vector3(0, 0, 1), Vector3(0, 0, 1), 4.0)
	_check("翻面R1.5:撞内折角后重力转为 +Z(墙即地面)", r[0])
	if r[0]:
		_measure("翻面R1.5 速度保持率 %.0f%%(弧前 %.1f → 上墙 %.1f m/s)" % [r[1] * 100.0, r[2], r[3]])
		_check("翻面R1.5:速度保持 ≥60%", r[1] >= 0.6)
	if not r[0] or r[1] < 0.6:
		_dump_trace("R1.5")

	# 继续爬到墙顶,从凸棱真正飞出(离面 >0.2s,排除弧-墙交界的微腾空)
	var t0 := Engine.get_physics_frames()
	while ball.airborne_time < 0.2 and _since(t0) < 3.0:
		await physics_frame
	_check("爬墙到顶后从凸棱飞出(离面 >0.2s)", ball.airborne_time >= 0.2)
	ball.auto_throttle = 0.0
	var w0: int = ball.wrap_count
	var back := await _wait_grounded(15.0)
	_measure("顶棱飞出:%.1fs 后回到面上,坠落 %.1fs,回环 +%d,落点 %s,重力 %s"
		% [back, ball.last_fall_time, ball.wrap_count - w0,
		str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("顶棱飞出:15s 内回到可行驶面", back >= 0.0)

# ―― 场景 2b:缓弧翻面对比(墙B,R3.0;东地面起步,短助跑) ――
func _phase_flip_wall_b() -> void:
	var r: Array = await _flip_run(Vector3(14.6, 1, -9), Vector3(1, 0, 0), Vector3(1, 0, 0), 4.0)
	_check("翻面R3.0:撞墙B后重力转为 +X", r[0])
	if r[0]:
		_measure("翻面R3.0 速度保持率 %.0f%%(弧前 %.1f → 上墙 %.1f m/s)" % [r[1] * 100.0, r[2], r[3]])
		_check("翻面R3.0:速度保持 ≥60%", r[1] >= 0.6)
	if not r[0] or r[1] < 0.6:
		_dump_trace("R3.0")
	ball.auto_throttle = 0.0

# ―― 场景 3:中速冲沟壑(断头)→ 穿循环空间落对面 ――
# 注意速度窗口:高速(≥20)会撞上对面沟壁被接住(也合法),中速(~15)
# 才会从沟壁下方穿过、走垂直回环落到对面地面上——这正是"沟壑=电梯"。
func _phase_gully() -> void:
	await _place(Vector3(-1, 1, 0), Vector3(1, 0, 0))   # 5m 助跑 ≈ 15 m/s 入沟
	var w0: int = ball.wrap_count
	ball.auto_throttle = 1.0
	var t0 := Engine.get_physics_frames()
	while ball.grounded and _since(t0) < 2.0:
		await physics_frame
	_check("沟壑:驶出边缘后离面(凸棱=飞出)", not ball.grounded)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("沟壑:%.1fs 回到面上,坠落 %.1fs,回环 +%d,落点 %s,重力 %s"
		% [back, ball.last_fall_time, ball.wrap_count - w0,
		str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("沟壑:15s 内回到可行驶面", back >= 0.0)
	_check("沟壑:确实穿过了循环空间(回环≥1)", ball.wrap_count - w0 >= 1)

# ―― 场景 4:南侧开放边缘驶出 ――
# 回环缝隙仅 0.3m:出界→回绕→被对侧几何接住可在 1 个物理步内完成,
# 轮询未必能看到"离面"瞬间,故以"重力方向被改变"为驶出成功的判据。
func _phase_south_edge() -> void:
	await _place(Vector3(-10, 1, -10), Vector3(0, 0, -1))
	var w0: int = ball.wrap_count
	ball.auto_throttle = 1.0
	var left := false
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		if not ball.grounded or ball.gravity_dir.dot(Vector3.DOWN) < 0.99:
			left = true
			break
	_check("侧缘:驶出边缘(离面或被新面接住)", left)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("侧缘:%.1fs 回到面上,回环 +%d,落点 %s,重力 %s"
		% [back, ball.wrap_count - w0, str(ball.global_position.snappedf(0.1)),
		str(ball.gravity_dir.snappedf(0.01))])
	_check("侧缘:15s 内回到可行驶面", back >= 0.0)

# ―― 场景 5:小弧(R0.75)全油门上 2m 台阶 ――
func _phase_step() -> void:
	await _place(Vector3(19, 1, -2), Vector3(0, 0, 1))
	ball.auto_throttle = 1.0
	var flipped := false
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		if ball.gravity_dir.dot(Vector3(0, 0, 1)) > 0.9:
			flipped = true
			break
	_check("台阶:小弧翻上台阶立面", flipped)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("台阶:越台后 %.1fs 稳定,最终落点 %s,重力 %s"
		% [back, str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("台阶:15s 内回到可行驶面", back >= 0.0)

# ―― 工具 ――
func _since(t0: int) -> float:
	return float(Engine.get_physics_frames() - t0) / 60.0

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

## 把球摆到指定位置朝向,清空动力学状态,落稳
func _place(pos: Vector3, head: Vector3) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = head
	ball.airborne_time = 0.0
	await _steps(25)

## 等待回到面上,返回耗时;超时返回 -1
func _wait_grounded(timeout: float) -> float:
	var t0 := Engine.get_physics_frames()
	while _since(t0) < timeout:
		await physics_frame
		if ball.grounded:
			return _since(t0)
	return -1.0

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
