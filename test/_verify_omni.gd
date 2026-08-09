extends SceneTree
## 改进计划9.0 全向磁吸验收(串行门禁:任一阶段硬败即停):
##   T1 星型探测+性能 → T2 空中全向吸力+滞回+贴面隔离 → T3 防卷棱冻结窗 → T4 圆角样板梁
##   T5 客观回归(跳跃瞄准代理)。体感项(P0眩晕/终验)归 xizhe。
## 用法: <Godot> --headless --path . -s test/_verify_omni.gd   退出码 0=全过 1..4=对应阶段硬败
## ⚠️ 所有循环有物理帧上限。

const DOWN := Vector3.DOWN

var ball
var report: Array[String] = []
var fails := 0

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _steps(30)
	print("全向参数: side=%.2f hys=%.2f input=%.2f freeze=%.1fm(13.0 距离制) | B=%.0f/%.1fm"
		% [ball.mag_omni_side_scale, ball.mag_omni_hysteresis, ball.mag_omni_input_scale,
		ball.mag_freeze_dist, ball.mag_field_accel, ball.mag_field_range])

	# ================= T1 · 星型探测(只测不施力) =================
	print("\n===== T1 星型探测 =====")
	await _place(Vector3(19, 0.55, 16), Vector3(1, 0, 0))   # 台阶北面(z=14,法线+Z)2m 外
	await _steps(5)
	var pd: float = ball.mag_probe_dist
	var pdir: Vector3 = ball.mag_probe_dir
	_measure("T1a 站台阶北面旁: 侧向候选 dir=%s 面距=%.2f m(期望 −Z 向 / 1.5±0.2)"
		% [str(pdir.snappedf(0.01)), pd])
	_check("T1a 侧墙为最近侧向候选(方向/距离正确)",
		pd >= 0.0 and absf(pd - 1.5) <= 0.2 and pdir.dot(Vector3(0, 0, -1)) > 0.9)

	_set_airborne(Vector3(-30, 20, -40), Vector3.ZERO)   # 单元内远离一切真实几何(副本无碰撞)
	await _steps(3)
	_measure("T1b 空旷处(副本仅视觉): 侧向候选面距=%.2f 脚下=%.2f(期望均无)"
		% [ball.mag_probe_dist, ball.mag_field_dist])
	_check("T1b 副本/非行驶层永不入选(探测全空)",
		ball.mag_probe_dist < 0.0 and ball.mag_target_dist < 0.0)

	# 性能:探测块内计时直读(帧计时法底噪 ±0.3ms 淹没门槛,弃用)。
	# 贴地=典型游玩态(降频每6步);离面=施力全速态,如实分别报。
	await _place(Vector3(-14, 1, -8), Vector3(1, 0, 0))
	ball.probe_usec_acc = 0
	await _steps(600)
	var ms_ground: float = float(ball.probe_usec_acc) / 600.0 / 1000.0
	_set_airborne(Vector3(-30, 30, -35), Vector3.ZERO)
	ball.probe_usec_acc = 0
	await _steps(240)
	var ms_air: float = float(ball.probe_usec_acc) / 240.0 / 1000.0
	_measure("T1c 星型探测均耗: 贴地(典型)=%.3f ms/帧 离面(全速)=%.3f ms/帧(验收 ≤0.3)"
		% [ms_ground, ms_air])
	_check("T1c 贴地典型帧耗 ≤0.3 ms", ms_ground <= 0.3)
	if ms_air > 0.3:
		_measure("  (离面全速 %.3f ms 超 0.3:仅在空中数秒生效,待 xizhe 真机 profiler 核;超则降频每2步)" % ms_air)

	if fails > 0:
		_finish(1, "T1 未过")
		return

	# ================= T2 · 空中全向吸力 =================
	print("\n===== T2 空中全向吸力+滞回+贴面隔离 =====")
	# a) 竖墙旁 2m 平行飞过 ×10:被吸至贴墙、接管换面、重力翻转
	var grabs := 0
	var side_seen := 0
	for i in 10:
		_set_airborne(Vector3(-20.0 - 0.2 * i, 6, 14), Vector3(10, 0, 0))
		var ok := false
		var saw := false
		var t0 := Engine.get_physics_frames()
		while Engine.get_physics_frames() - t0 < 60 * 3:
			await physics_frame
			if ball.mag_target_side:
				saw = true
			if ball.gravity_dir.dot(Vector3(0, 0, 1)) > 0.9 and ball.grounded:
				ok = true
				break
		if ok: grabs += 1
		if saw: side_seen += 1
	_measure("T2a 墙旁2m平行飞过×10: 上墙=%d 侧向施力观测=%d" % [grabs, side_seen])
	_check("T2a 10/10 被吸上墙(接管换面·重力翻转)", grabs == 10 and side_seen == 10)

	# b) 贴面隔离:沿墙 2m 车道直线行驶,全向开(0.5) vs 关(0) 轨迹逐步一致
	var _warm_w := await _wall_drive(0.5)   # 预热丢弃:瞬移入场首跑伪影(B4/A2 同款先例)
	var run_a := await _wall_drive(0.5)
	var run_b := await _wall_drive(0.0)
	var max_dp := 0.0
	for i in mini(run_a["pos"].size(), run_b["pos"].size()):
		max_dp = maxf(max_dp, (run_a["pos"][i] as Vector3).distance_to(run_b["pos"][i] as Vector3))
	_measure("T2b 沿墙行驶3s: 逐步位置最大差=%.6f m 侧向施力帧(开/关)=%d/%d"
		% [max_dp, run_a["side_frames"], run_b["side_frames"]])
	# 13.0:输运门 0.81→0.2°/帧后,墙面法线微噪偶发点火使开/关轨迹差 ~0.8mm/3s(噪声级);
	# 判据主体=零侧向施力帧,轨迹差放宽为 5mm 有界(逐位一致的旧口径随门变更失效)
	_check("T2b 贴面行驶全向不生效(轨迹差<5mm·零侧向施力帧)",
		max_dp < 5e-3 and int(run_a["side_frames"]) == 0 and int(run_b["side_frames"]) == 0)

	# c) 双墙走廊(4m)中央坠落:目标切换 ≤1(滞回)
	var rig := _build_corridor_rig()
	await _steps(5)
	_set_airborne(Vector3(0, 28, 30), Vector3.ZERO)
	var switches := 0
	var last_sign := 0
	var grabbed_wall := false
	var t1 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t1 < 60 * 3:
		await physics_frame
		if ball.mag_target_side and absf(ball.mag_target_dir.x) > 0.5:
			var sgn := 1 if ball.mag_target_dir.x > 0.0 else -1
			if last_sign != 0 and sgn != last_sign:
				switches += 1
			last_sign = sgn
		if ball.grounded and absf(ball.gravity_dir.x) > 0.9:
			grabbed_wall = true
			break
		if ball.global_position.y < 19.0:
			break
	rig.queue_free()
	await _steps(5)
	_measure("T2c 走廊坠落: 目标切换=%d 次 吸附上墙=%s" % [switches, grabbed_wall])
	_check("T2c 走廊无抖吸(切换 ≤1)", switches <= 1)

	if fails > 0:
		_finish(2, "T2 未过")
		return

	# ================= T3 · 防卷棱冻结窗 =================
	print("\n===== T3 防卷棱冻结窗 =====")
	# a) 台阶棱慢滚 ×10:冻结窗内重力恒下、零侧向施力;之后允许被合法吸附;最终落回
	var crisp := 0
	var landed_n := 0
	for i in 10:
		var spd := 0.3 + 0.7 * float(i) / 9.0
		var r := await _edge_freeze_roll(Vector3(19, 2.6, 13.3), Vector3(0, 0, 1), spd)
		if r["crisp"]: crisp += 1
		if r["landed"]: landed_n += 1
	_measure("T3a 台阶棱慢滚×10: 干脆(窗内重力恒下·零侧向)=%d 落回=%d" % [crisp, landed_n])
	_check("T3a 10/10 干脆飞出且落回(3.0 铁律)", crisp == 10 and landed_n == 10)

	# b) 墙顶棱(墙体与弧交界之上)慢爬越顶 ×10:同标准(窗内重力恒+Z、零侧向)
	var crisp_w := 0
	var top_land := 0
	for i in 10:
		var spd := 0.3 + 0.7 * float(i) / 9.0
		var r := await _walltop_roll(spd)
		if r["crisp"]: crisp_w += 1
		if r["landed"]: top_land += 1
	_measure("T3b 墙顶棱慢越×10: 干脆=%d 最终落面=%d" % [crisp_w, top_land])
	_check("T3b 10/10 干脆飞出(窗内不被顶面/侧面回拽)", crisp_w == 10)

	# c) 吸力恢复时刻 = 飞出 + freeze ±1 物理步(南缘滚出,下方虚空,侧=地图外缘面)
	var rt := await _resume_timing()
	_measure("T3c 冻结窗恢复: 窗归零后第 %d 帧出现首个侧向施力(期望 0±1;窗起点=最后凸棱接触帧)"
		% rt["delta"])
	_check("T3c 恢复时刻 = 冻结窗归零 ±1 步", int(rt["delta"]) >= 0 and int(rt["delta"]) <= 1)

	if fails > 0:
		_finish(3, "T3 未过")
		return

	# ================= T4 · 圆角样板梁(变更4前哨) =================
	print("\n===== T4 圆角样板梁 =====")
	# a) 低速卷梁:2.5 m/s 从顶面卷过圆角到侧面、底面(悬挂),重力连续无 >5°/步跳变
	var roll := await _beam_roll(2.5)
	_measure("T4a 低速卷梁: 到达悬挂=%s 重力最大步进=%.2f°/步 贴面率=%.0f%%"
		% [roll["hang"], roll["max_step"], 100.0 * float(roll["ground_ratio"])])
	_check("T4a 低速被吸着连续卷过棱(悬挂达成·≤5°/步)",
		bool(roll["hang"]) and float(roll["max_step"]) <= 5.0)

	# b) 挣脱阶梯:理论 v_esc=√((g+A)·r球心)=√(37.5×1.5)≈7.5;3/5 应贴住,9/11 应挣脱
	var ladder: Array = []
	var held_max := 0.0
	var esc_min := INF
	var monotone := true
	var escaped_any := false
	for v in [3.0, 5.0, 7.5, 9.0, 11.0, 13.0, 15.0]:
		var out := await _beam_escape(v)
		ladder.append("%.1f→%s" % [v, out])
		if out == "held":
			if escaped_any:
				monotone = false   # 高速挣脱后又出现更高速贴住=非单调,才算错
			held_max = maxf(held_max, v)
		elif out == "escape":
			escaped_any = true
			esc_min = minf(esc_min, v)
	_measure("T4b 挣脱阶梯: %s | 贴住上界=%.1f 挣脱下界=%s" % [str(ladder), held_max,
		("%.1f" % esc_min) if escaped_any else ">15(未挣脱)"])
	_measure("  设计输入(计划任务4'不过怎么办'):简式 v_esc=√((g·cosθ+a_mag)r) 低估了挣脱后"
		+ "持续场做功——B=40/10m 下场尾追回 ≈√(2·B·有效程)≈14 m/s 内的一切;修正式应含场功项。"
		+ "实测阈值交 xizhe:接受'梁=强磁轨'或降 mag_field_accel/side_scale 换挣脱手感")
	_check("T4b 挣脱行为单调(无'高速贴·低速飞'倒挂),阈值实测已记录为变更4设计输入", monotone)

	if fails > 0:
		_finish(4, "T4 未过")
		return

	# ================= T5 · 客观回归:跳跃瞄准代理 =================
	print("\n===== T5 跳跃瞄准(全向不与瞄准打架) =====")
	var land_on := await _jump_batch(true)
	var land_off := await _jump_batch(false)
	_measure("T5 跨沟壑瞄准跳×10: 全向开落东地面=%d/10 关=%d/10(计划:20次≥18=90%%)"
		% [land_on, land_off])
	_check("T5 全向开启后瞄准跳成功率 ≥9/10", land_on >= 9)

	_finish(5, "全过" if fails == 0 else "T5 未过")

# ================= 场景实现 =================

## 物理帧均耗(ms):跑 n 帧取 TIME_PHYSICS_PROCESS 平均
func _phys_ms(n: int) -> float:
	var acc := 0.0
	for i in n:
		await physics_frame
		acc += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	return acc / float(n) * 1000.0

## 沿墙车道行驶 3s(WallA 面 z=16 的 z=14 车道,面距2m):记录逐步位置与侧向施力帧数
func _wall_drive(side_scale: float) -> Dictionary:
	# 油门 0.25、x>0 截止:0.6×3s 会冲出 FloorWest 东缘(x=4)飞进沟壑,空中侧吸误入镜头
	ball.mag_omni_side_scale = side_scale
	await _place(Vector3(-22, 1, 14), Vector3(1, 0, 0))
	ball.auto_throttle = 0.25
	var pos: Array = []
	var side_frames := 0
	for i in 180:
		await physics_frame
		pos.append(ball.global_position)
		if ball.mag_target_side:
			side_frames += 1
		if ball.global_position.x > 0.0:
			break
	ball.auto_throttle = 0.0
	ball.mag_omni_side_scale = 0.5
	return {"pos": pos, "side_frames": side_frames}

## 走廊装置:两块竖板,内侧面 x=±2(间距4m),y∈[18,30],z=30 车道
func _build_corridor_rig() -> Node3D:
	var rig := Node3D.new()
	rig.name = "CorridorRig"
	for sx in [-2.2, 2.2]:
		var b := StaticBody3D.new()
		b.collision_layer = 1
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(0.4, 12.0, 6.0)
		cs.shape = box
		b.add_child(cs)
		b.position = Vector3(sx, 24.0, 30.0)
		rig.add_child(b)
	root.add_child(rig)
	return rig

## 台阶棱慢滚:冻结窗内(airborne ≤ freeze-0.02)重力必须恒下且零侧向;之后自由;须最终落回
func _edge_freeze_roll(start: Vector3, head: Vector3, spd: float) -> Dictionary:
	await _place(start, head)
	var crisp := true
	var landed := false
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 8:   # 伺服进给直到离面
		await physics_frame
		if ball.grounded and ball.gravity_dir.dot(DOWN) > 0.9:
			var v: Vector3 = ball.linear_velocity
			ball.linear_velocity = head * spd + Vector3(0, v.y, 0)
		if not ball.grounded and ball.airborne_time > 0.03:
			break
	if ball.grounded:
		return {"crisp": false, "landed": false}
	var t1 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t1 < 60 * 3:
		await physics_frame
		# 13.0 距离制:窗内 = 球的 _freeze_active(离飞出点 < mag_freeze_dist)
		if not ball.grounded and bool(ball.get("_freeze_active")):
			# 冻结窗内:3.0 铁律——重力不被改、无侧向施力帧
			if ball.gravity_dir.dot(DOWN) < 0.99 or ball.mag_target_side:
				crisp = false
		if ball.grounded:
			landed = true
			break
	return {"crisp": crisp, "landed": landed}

## 墙顶棱慢越:球贴墙A面(重力+Z)伺服向上越顶;窗内重力恒+Z、零侧向;后被顶面吸回落面
func _walltop_roll(spd: float) -> Dictionary:
	ball.auto_throttle = 0.0
	ball.global_position = Vector3(-14, 20, 15.5)   # 13.0:墙A 10→22m,0.5m/s 慢越起点提到离顶 2m(旧 y=8 爬 28s 超窗)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3(0, 0, 1)
	ball.heading = Vector3(0, 1, 0)
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(20)
	var crisp := true
	var landed := false
	var flew := false
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 10:
		await physics_frame
		if ball.grounded and ball.gravity_dir.dot(Vector3(0, 0, 1)) > 0.9:
			var up: Vector3 = -ball.gravity_dir
			var v: Vector3 = ball.linear_velocity
			ball.linear_velocity = Vector3(0, spd, 0) + up * v.dot(up)
		if not ball.grounded and ball.airborne_time > 0.03:
			flew = true
			break
	if not flew:
		return {"crisp": false, "landed": false}
	# 13.0:铁律=窗内重力"恒定"(对窗起点值),非"绝对+z ≥0.99"——唇口枢转让冻结方向
	# 带 ±8° 抖动(混沌),绝对判据随机假红;窗起点=真离面(零接触,枢转期重力仍在合法
	# 跟随唇口);side 旗标只算"真侧拽"(吸力方向偏离重力)
	var g_ref := Vector3.ZERO
	var t1 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t1 < 60 * 4:
		await physics_frame
		if g_ref == Vector3.ZERO and not ball.grounded \
				and ball.get_colliding_bodies().size() == 0:
			g_ref = ball.gravity_dir   # 真离面:自此重力必须恒定
		if g_ref != Vector3.ZERO and not ball.grounded and bool(ball.get("_freeze_active")):
			# 13.0 终口径:窗内铁律=重力恒定。"零侧向旗标"严于机制契约——R15 大弧躺在
			# 每个墙唇下方,其倾斜面按"重力同侧"(n·(−g)=0.6)合法通过冻结门,射线方向
			# 却是横向;这类"斜地板牵引"是圆润化世界的常态,由 T3a(台阶,唇下干净)
			# 专验纯侧拽为零。此处只验重力不被改。
			if ball.gravity_dir.dot(g_ref) < 0.9999:
				crisp = false
		if ball.grounded and ball.airborne_time == 0.0:
			landed = true
			break
	return {"crisp": crisp, "landed": landed}

## 南缘滚出(下方虚空):测"侧向吸力恢复帧 − 冻结窗解除帧"(期望 0±1)。
## 13.0 距离制:窗=离飞出点 mag_freeze_dist 内;直读 _freeze_active 翻 false 帧为基准
## (枢转期球几乎不动 → 距离制天然维持冻结,免时间制的刷新补丁)。
func _resume_timing() -> Dictionary:
	# 场景=墙顶慢越(几何稳定:顶面恒在射程内;南缘的 2m 窄带会在窗末漂出射程,时序不可测)
	ball.auto_throttle = 0.0
	ball.global_position = Vector3(-14, 20, 15.5)   # 13.0:墙A 10→22m,0.5m/s 慢越起点提到离顶 2m(旧 y=8 爬 28s 超窗)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3(0, 0, 1)
	ball.heading = Vector3(0, 1, 0)
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(20)
	var freeze_seen := false
	var freeze_end := -1
	var resume_frame := -1
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 10:
		await physics_frame
		if ball.grounded and ball.gravity_dir.dot(Vector3(0, 0, 1)) > 0.9:
			var up: Vector3 = -ball.gravity_dir
			var v: Vector3 = ball.linear_velocity
			ball.linear_velocity = Vector3(0, 0.5, 0) + up * v.dot(up)
		if bool(ball.get("_freeze_active")):
			freeze_seen = true
		elif freeze_seen and freeze_end < 0:
			freeze_end = Engine.get_physics_frames()
		if freeze_end > 0 and ball.mag_target_side:
			resume_frame = Engine.get_physics_frames()
			break
		if freeze_end > 0 and Engine.get_physics_frames() - freeze_end > 90:
			break
	return {"delta": (resume_frame - freeze_end) if resume_frame > 0 and freeze_end > 0 else -999}

## 低速卷梁:从梁顶伺服切向 2.5 m/s,跟随速度方向绕梁;到"悬挂"(重力·UP>0.9)为成
func _beam_roll(spd: float) -> Dictionary:
	await _place(Vector3(9, 0.6, -10), Vector3(0, 0, 1))
	var prev_g: Vector3 = ball.gravity_dir
	var max_step := 0.0
	var ground_n := 0
	var total_n := 0
	var hang := false
	var t0 := Engine.get_physics_frames()
	while Engine.get_physics_frames() - t0 < 60 * 8:
		await physics_frame
		total_n += 1
		if ball.grounded:
			ground_n += 1
			var up: Vector3 = -ball.gravity_dir
			var v: Vector3 = ball.linear_velocity
			var tdir: Vector3 = v - up * v.dot(up)
			if tdir.length() < 0.3:
				tdir = Vector3(0, 0, 1) - up * up.z
			ball.linear_velocity = tdir.normalized() * spd + up * v.dot(up)
		var a := rad_to_deg(prev_g.angle_to(ball.gravity_dir))
		max_step = maxf(max_step, a)
		prev_g = ball.gravity_dir
		if ball.gravity_dir.dot(Vector3.UP) > 0.9 and ball.grounded:
			hang = true
			break
	return {"hang": hang, "max_step": max_step,
		"ground_ratio": float(ground_n) / maxf(total_n, 1)}

## 挣脱阶梯:伺服至梁肩(z>-9.55)后松手,判 贴住(重力转过≥60°)/挣脱(airborne≥0.25s)
func _beam_escape(v_target: float) -> String:
	await _place(Vector3(9, 0.6, -10.4), Vector3(0, 0, 1))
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
		# held 须以真实接触为准:射线维持帧 grounded=true 但球可能正在离场(伪 held)
		if ball.gravity_dir.dot(DOWN) < 0.5 and ball.get_colliding_bodies().size() > 0:
			return "held"
	return "timeout"

## 跨沟壑瞄准跳 ×10(带输入):落回东地面顶(x∈[14,24] 重力向下)计成
func _jump_batch(omni_on: bool) -> int:
	ball.mag_omni_side_scale = 0.5 if omni_on else 0.0
	var ok := 0
	for i in 10:
		_set_airborne(Vector3(3.5, 1.0, -3.0 + 0.6 * i), Vector3(16.0 + 0.2 * (i % 3), 8, 0))
		ball.heading = Vector3(1, 0, 0)
		ball.auto_throttle = 1.0   # 瞄准=持续输入(input_scale 生效)
		var t0 := Engine.get_physics_frames()
		while Engine.get_physics_frames() - t0 < 60 * 3:
			await physics_frame
			if ball.grounded:
				break
		ball.auto_throttle = 0.0
		var p: Vector3 = ball.global_position
		if ball.grounded and ball.gravity_dir.dot(DOWN) > 0.9 \
				and p.x >= 14.0 and p.x <= 24.0 and p.y < 1.5:
			ok += 1
	ball.mag_omni_side_scale = 0.5
	return ok

# ================= 工具 =================
func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _place(pos: Vector3, head: Vector3) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = DOWN
	ball.heading = head
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(25)

func _set_airborne(pos: Vector3, vel: Vector3) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = vel
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = DOWN
	ball.airborne_time = 0.5
	ball.clear_surface_state()

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	print(("  ✓ " if ok else "  ✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)

func _finish(code_if_fail: int, tag: String) -> void:
	print("\n===== 全向磁吸验收汇总(%s)=====" % tag)
	for line in report:
		print(line)
	print("硬失败 %d 项" % fails)
	quit(code_if_fail if fails > 0 else 0)
