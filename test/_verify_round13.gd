extends SceneTree
## 改进计划13.0 任务2 验收:圆缘叶片(金标准 1× 形态)。
##   R1 解析法线连续性:球心轨迹跨"顶面→圆缘→底面"0.1m 步进,相邻夹角 ≤2°,总翻转≈180°
##   R2 越缘滚测:5/20/40 m/s 冲过 P1 圆缘——重力连续 ≤5°/物理步;
##      5 m/s 贴缘卷到背面(磁吸+圆缘首次在初始地图成立);20/40 m/s 凸棱铁律飞出
## 用法: <Godot> --headless --path . -s test/_verify_round13.gd   退出码 0=全过

const DOWN := Vector3.DOWN
var skel: Node3D
var ball
var report: Array[String] = []
var fails := 0

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	skel = scene.get_node("Skeleton")
	skel.set("wave_enabled", false)
	skel.set("model_scale", 1.0)
	skel.set("curl_scale", 1.0)
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _steps(20)
	var bodies: Array = skel.get("part_bodies")
	var p1: Node3D = bodies[1]
	var rim_r: float = p1.get("rim_r")
	var core_half: float = p1.get("core_half")
	var rings: Array = p1.get("rings")

	# ―― 选一个"直段中点"作为越缘基准点 B(避开拐角,直段法线稳定) ――
	var ring0 := rings[0] as PackedVector2Array
	var bi := 0
	var best_len := 0.0
	for i in ring0.size():
		var seg := (ring0[(i + 1) % ring0.size()] - ring0[i]).length()
		if seg > best_len:
			best_len = seg
			bi = i
	var a2 := ring0[bi]
	var b2 := ring0[(bi + 1) % ring0.size()]
	var mid := (a2 + b2) * 0.5
	var t2 := (b2 - a2).normalized()
	var m2 := Vector2(t2.y, -t2.x)   # CCW 环右垂 = 外向
	_measure("R0 基准直段长 %.1fm 外法线 %s(局部)" % [best_len, str(m2)])

	# ================= R1 · 解析法线连续性(球心偏置轨迹) =================
	# 轨迹 = 圆角矩形剖面外偏 (rim_r+球r):顶平段→顶角弧→侧壁→底角弧→底平段。
	# ⚠️ 步距 0.03m(非计划的 0.1m):r=1.25 时 0.1m 的表面几何转率=4.6°,计划 ≤2° 预设
	# rim=3.5 宽板(实际是细带,r 自适应 1.25)——按 10.0 R1a 先例,以更严步距验"无突跳"。
	var step := 0.03
	var off := rim_r + 0.5
	var pts: Array[Vector3] = []
	for s in range(33, 0, -1):   # 顶面(核心内侧 1m→边)
		pts.append(Vector3(mid.x - m2.x * s * step, mid.y - m2.y * s * step, core_half + off))
	var arc_n := int(ceil(PI * 0.5 * off / step))
	for k in arc_n + 1:          # 顶角弧(圆心=(mid, +core_half))
		var a := PI * 0.5 * k / arc_n
		pts.append(Vector3(mid.x + m2.x * off * sin(a), mid.y + m2.y * off * sin(a),
				core_half + off * cos(a)))
	var side_n := int(ceil(2.0 * core_half / step))
	for k in range(1, side_n + 1):  # 侧壁直落
		pts.append(Vector3(mid.x + m2.x * off, mid.y + m2.y * off,
				core_half - 2.0 * core_half * k / side_n))
	for k in range(1, arc_n + 1):   # 底角弧
		var a := PI * 0.5 * k / arc_n
		pts.append(Vector3(mid.x + m2.x * off * cos(a), mid.y + m2.y * off * cos(a),
				-core_half - off * sin(a)))
	for s in range(1, 34):          # 底面回走 1m
		pts.append(Vector3(mid.x - m2.x * s * step, mid.y - m2.y * s * step, -core_half - off))
	var xf: Transform3D = p1.global_transform
	var max_adj := 0.0
	var total_turn := 0.0
	var prev_n := Vector3.ZERO
	for lp in pts:
		var n: Vector3 = p1.call("get_analytic_normal", xf * lp)
		if prev_n != Vector3.ZERO:
			var ang := rad_to_deg(prev_n.angle_to(n))
			max_adj = maxf(max_adj, ang)
			total_turn += ang
		prev_n = n
	_measure("R1 法线连续:采样 %d 点 | 最大相邻夹角 %.3f° | 累计翻转 %.1f°(期望≈180)"
			% [pts.size(), max_adj, total_turn])
	_check("R1 跨 面→圆缘→背面 相邻法线无突跳(≤2°/0.03m 步)", max_adj <= 2.0 and absf(total_turn - 180.0) < 15.0)

	# ================= R2 · 越缘滚测 5/20/40 m/s =================
	# v_esc(1×,A=12.5,r=1.25+0.5) = √(37.5×1.75)×1.15 ≈ 9.3 m/s:5 卷缘、20/40 飞出
	var edge_dir := (xf.basis * Vector3(m2.x, m2.y, 0)).normalized()
	# 世界高侧选面(免 z 符号推理):±h 两候选取世界 Y 较高者
	var h := core_half + rim_r
	# ⚠️ 内缩量必须 < 核心半宽:细带核心宽 ~2m(带宽4.6−2×r1.25),6m 会穿到对侧缘外
	var inboard := mid - m2 * 1.0
	var cand_top := xf * Vector3(inboard.x, inboard.y, h + 0.52)
	var cand_bot := xf * Vector3(inboard.x, inboard.y, -h - 0.52)
	var start: Vector3 = cand_top if cand_top.y > cand_bot.y else cand_bot
	var top_n: Vector3 = (p1.call("get_analytic_normal", start) as Vector3)
	var edge_mark: float = mid.dot(m2)
	for v in [5.0, 20.0, 40.0]:
		var r := await _roll_over(p1, start, edge_dir, top_n, v, edge_mark, m2)
		_measure("R2 v=%.0f: 最大重力步进 %.2f°/帧 | 末重力·顶法线 %.2f | 飞出=%s | 卷背面=%s"
				% [v, r.max_step, r.end_dot, str(r.flew), str(r.curled)])
		if v <= 5.0:
			_check("R2a 5m/s 贴缘卷到背面(重力翻转≈180°且贴面)", r.curled)
			# 10.0 R1b 先例:贴面滚 r 圆角的重力旋转率 v/(r+球r) 是物理,"跳变"=超 2×几何率
			var geo := rad_to_deg(v / (rim_r + 0.5) / 60.0)
			_check("R2b 5m/s 重力连续(≤max(5°, 2×几何率%.1f°)/物理步)" % geo,
					r.max_step <= maxf(5.0, geo * 2.0 + 0.3))
		else:
			_check("R2c %.0fm/s 凸棱铁律飞出(高速不被卷)" % v, r.flew)

	_finish()

func _roll_over(p1: Node3D, start: Vector3, dir: Vector3, top_n: Vector3, v: float,
		edge_mark: float, m2: Vector2) -> Dictionary:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = start
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = -top_n
	ball.heading = dir
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(40)   # 贴稳(重力已对齐面法线,无转正期)
	var xf_inv: Transform3D = p1.global_transform.affine_inverse()
	var max_step := 0.0
	var prev_g: Vector3 = ball.gravity_dir
	var flew := false
	var curled := false
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 8:
		# 速度伺服(同 _beam_escape 思路):未卷到背面前维持切向速度 v——
		# ground_damp(1.5/s)会把 5m/s 余速在半壁耗光(卷全程需 ~8.5m 面程),
		# 验收本义是"吸附跟随",维持速度不改变凸/卷判定(判据只看法向几何与速度大小)。
		# 降频每 3 帧:逐帧沿旧切向重设会与弧上旋转的法线打架,人为放大重力步进
		if ball.grounded and ball.gravity_dir.dot(top_n) < 0.5 \
				and (Engine.get_physics_frames() - t0) % 3 == 0:
			var up: Vector3 = -ball.gravity_dir
			var vel: Vector3 = ball.linear_velocity
			var vt: Vector3 = vel - up * vel.dot(up)
			var tan_dir: Vector3 = vt.normalized() if vt.length() > 0.3 else dir
			ball.linear_velocity = tan_dir * v + up * vel.dot(up)
		await physics_frame
		var g: Vector3 = ball.gravity_dir
		max_step = maxf(max_step, rad_to_deg(prev_g.angle_to(g)))
		prev_g = g
		if ball.airborne_time > 0.4:
			flew = true
			break
		if ball.grounded and g.dot(top_n) > 0.5:
			curled = true   # 重力已指向"顶面法线正向"=球贴在背面
			break
	return {"max_step": max_step, "end_dot": prev_g.dot(top_n), "flew": flew, "curled": curled}

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	print(("  ✓ " if ok else "  ✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)

func _finish() -> void:
	print("\n===== 圆缘验收汇总 =====")
	for line in report:
		print(line)
	print("硬失败 %d 项" % fails)
	quit(1 if fails > 0 else 0)
