extends SceneTree
## 改进计划11.0 验收:骨架初始地图(任务2 静态场景 / 任务3 行波驱动 / 任务4 数据)
## 用法: <Godot> --headless --path . -s test/_verify_skeleton.gd   退出码 0=全过
## 快速迭代: VERIFY_FAST=1 环境变量把 60s 静止/20s 携带缩短(交付验收必须全时长跑)。
##
## 黄金值:test/fixtures/skeleton_fk_golden.json(tools/skeleton_fk_golden.py 按源 FK 语义
## 独立实现产出)——GDScript FK 与 Python FK 双实现互证,不自证。

const FIXTURE := "res://test/fixtures/skeleton_fk_golden.json"
const DATA := "res://assets/skeleton/skeleton_data.json"
const EXPECT_COLORS := ["d8b25a", "458fd3", "45acd3", "45cad3", "45d3be", "45d3a0",
		"45d382", "45d364", "45d346", "61d345", "c46a4a"]
# 13.0 圆缘化后网格计数由生成器决定,碰撞面数改为与 JSON 数据一致(不再硬编码源计数)

var fixture: Dictionary
var scene: Node
var skel: Node3D
var ball
var report: Array[String] = []
var fails := 0
var fast := false

func _initialize() -> void:
	Engine.time_scale = 1.0   # 教训:物理验证必须 time_scale=1
	fast = OS.get_environment("VERIFY_FAST") == "1"
	if fast:
		print("⚠ VERIFY_FAST=1:静止/携带时长缩短,仅供迭代,不作交付验收")
	fixture = _load_json(FIXTURE)
	if fixture.is_empty():
		print("缺 fixture——先跑 tools/skeleton_fk_golden.py")
		quit(2)
		return
	scene = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	skel = scene.get_node("Skeleton")
	skel.set("wave_enabled", false)   # S2 静态验收形态;_ready 前设置
	# S1–S4 = 金标准态(1:1400、卷曲 1.0):与 Python 黄金值/HTML 源对照的锚定形态。
	# 场景默认(×10、卷曲 0.75,xizhe 反馈)另在 S5 按实例值验。
	skel.set("model_scale", 1.0)
	skel.set("curl_scale", 1.0)
	skel.set("bob_m", 14.0)
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _steps(10)

	# ================= S1 · 数据与建体 =================
	print("\n===== S1 建体(任务2) =====")
	var bodies: Array = skel.get("part_bodies")
	_check("S1a 11 件 AnimatableBody3D", bodies.size() == 11
			and bodies.all(func(b): return b is AnimatableBody3D))
	var sync_ok := true
	var col_ok := true
	var tri_ok := true
	for i in bodies.size():
		var b: AnimatableBody3D = bodies[i]
		sync_ok = sync_ok and b.sync_to_physics
		var mat: StandardMaterial3D = (b.get_node("Mesh") as MeshInstance3D).material_override
		if mat.albedo_color.to_html(false).to_lower() != EXPECT_COLORS[i]:
			col_ok = false
			_measure("S1b P%d 材质 %s ≠ 期望 %s" % [i, mat.albedo_color.to_html(false), EXPECT_COLORS[i]])
		var shape = (b.get_node("Collision") as CollisionShape3D).shape
		var expect_f: int = (_load_json(DATA)["parts"][i]["faces"] as Array).size() if i == 0 else _json_faces(i)
		if not (shape is ConcavePolygonShape3D
				and (shape as ConcavePolygonShape3D).get_faces().size() == expect_f * 3):
			tri_ok = false
	_check("S1b 逐件材质 albedo 与源 hex 相等(颜色断言脚本)", col_ok)
	_check("S1c 逐件 trimesh 碰撞面数 = JSON 数据面数(13.0 圆缘网格)", tri_ok)
	_check("S1d 全件 sync_to_physics", sync_ok)

	# 静态 FK 黄金值(wave off = curl base 摆位)
	_check("S1e 静态位形 FK = Python 黄金值", _pose_matches(fixture["static"][0]))

	# 碰撞功能与绕序:沿 P1 顶面法线向下打射线,须命中 P1 且法线朝外
	var sp := _v3(fixture["spawn_static"]["pos"])
	var n := _v3(fixture["spawn_static"]["normal"])
	var hit := _ray(sp + n * 2.0, sp - n * 8.0)
	_check("S1f 射线命中 P1 trimesh 且法线外向(绕序正确)",
			(not hit.is_empty()) and hit.collider == bodies[1] and hit.normal.dot(n) > 0.999)

	if fails > 0:
		_finish(1, "S1 未过,后续不跑")
		return

	# ================= S2 · 球置 P1 静止 60s(任务2) =================
	print("\n===== S2 静止吸附(任务2) =====")
	var hold := 12.0 if fast else 60.0
	await _place_on(sp, n)
	await _steps(int(5.0 * 60))   # 落面+镇定 5s(瞬移入场首跑伪影,预热丢弃)
	var p0: Vector3 = ball.global_position
	var frames := int(hold * 60)
	var ground_n := 0
	var max_drift := 0.0
	var max_speed := 0.0
	var min_gdot := 1.0
	for i in frames:
		await physics_frame
		if ball.grounded:
			ground_n += 1
		max_drift = maxf(max_drift, (ball.global_position - p0).length())
		max_speed = maxf(max_speed, ball.linear_velocity.length())
		min_gdot = minf(min_gdot, (-ball.gravity_dir).dot(n))
	_measure("S2 %.0fs:grounded %.1f%% | 漂移 %.3fm | 峰速 %.3fm/s | min(up·n)=%.4f"
			% [hold, 100.0 * ground_n / frames, max_drift, max_speed, min_gdot])
	_check("S2a grounded=√ 全程(≥99.5%)", ground_n >= int(frames * 0.995))
	_check("S2b 重力=−叶面法线(up·n ≥ 0.999)", min_gdot >= 0.999)
	_check("S2c 无滑移(漂移 ≤ 0.15m)", max_drift <= 0.15)
	_check("S2d 无抖动(峰速 ≤ 0.08m/s)", max_speed <= 0.08)

	# ================= S3 · 行波驱动(任务3) =================
	print("\n===== S3 行波(任务3,原观感参数) =====")
	skel.set("wave_enabled", true)
	skel.set("amp_deg", fixture["params_original"]["amp_deg"])
	skel.set("freq_hz", fixture["params_original"]["freq_hz"])
	skel.set("bob_m", fixture["params_original"]["bob_m"])

	# 周期实测 + 黄金值对照都在同一采样循环内做:
	# ⚠️ sync_to_physics 体在物理帧外写 transform 不生效(读回=物理步提交态),
	# 直接 apply_pose+读 是无效模式——必须驱动 N 帧后循环内读(黄金值取整帧时刻)。
	ball.global_position = Vector3(0, 200, 0)   # 挪开球,不干扰
	ball.linear_velocity = Vector3.ZERO
	skel.set("_frame", 0)
	var t_arr: Array[float] = []
	var a_arr: Array[float] = []
	var samples: Array = fixture["wave_original"]
	var sample_hits := 0
	var wave_ok := true
	for i in int(8.3 * 60):
		await physics_frame
		var tn: float = skel.call("time_now")
		t_arr.append(tn)
		a_arr.append(_scene_joint_angle(bodies, 0) + 0.26)   # −base0
		for s in samples:
			if absf(tn - float(s["t"])) < 1e-6:
				sample_hits += 1
				if not _pose_matches(s):
					wave_ok = false
					_measure("S3 黄金值失配 @t=%.4f" % tn)
	_check("S3a 行波 FK = Python 黄金值(t=0.7/1.95/3.05,循环内比对)",
			wave_ok and sample_hits == samples.size())
	var crossings: Array[float] = []
	for i in range(1, a_arr.size()):
		if a_arr[i - 1] < 0.0 and a_arr[i] >= 0.0:
			var f := a_arr[i - 1] / (a_arr[i - 1] - a_arr[i])
			crossings.append(lerpf(t_arr[i - 1], t_arr[i], f))
	var period := 0.0
	if crossings.size() >= 2:
		period = (crossings[crossings.size() - 1] - crossings[0]) / (crossings.size() - 1)
	_measure("S3b 周期实测 = %.4fs(期望 2.632±0.05,升沿 %d 次)" % [period, crossings.size()])
	_check("S3b 周期 2.63±0.05s", absf(period - 1.0 / 0.38) <= 0.05)

	# 确定性拆两半验:①帧推进速率正确 = 上面 S3b 用真实场景采样实测周期(已覆盖);
	# ②长时限时基数值稳定 = 时基是"整数帧×定步长"单次乘法,把帧计数拨到 36000(=10min)
	# 与 Python 闭式解比对(无逐帧浮点累加,不存在累积漂移路径;如实标注,非 10 分钟实跑)。
	skel.set("_frame", 36000)
	var drift_max := 0.0
	var t600: Array = fixture["theta0_original_t600"]
	for k in 10:
		drift_max = maxf(drift_max, absf(rad_to_deg(float(skel.call("joint_theta", k, -1.0)) - float(t600[k]))))
	_measure("S3c 时基@36000帧 vs Python 闭式解相位差 = %.9f°(速率正确性由 S3b 实测覆盖)" % drift_max)
	_check("S3c 确定性:漂移 < 0.5°", drift_max < 0.5)
	skel.set("_frame", 0)

	# ================= S4 · 携带 + 叶尖速度(任务3/4,地图参数) =================
	print("\n===== S4 携带与叶尖速度(地图可玩参数) =====")
	skel.set("amp_deg", float(fixture["params_map"]["amp_deg"]))   # 地图起步组全量从 fixture 读
	skel.set("freq_hz", float(fixture["params_map"]["freq_hz"]))   # (防再生后与硬编码脱钩)
	skel.set("bob_m", float(fixture["params_map"]["bob_m"]))
	skel.set("_frame", 0)
	var sp2 := _v3(fixture["spawn_map_t0"]["pos"])
	var n2 := _v3(fixture["spawn_map_t0"]["normal"])
	await _place_on(sp2, n2)
	await _steps(int(5.0 * 60))
	# 判据按计划口径:携带=不被动甩出叶片(留在 P1 上)、不穿透(无隧穿突变)、不抖飞。
	# 相对漂移本身是真实物理(加速平台上的滚动球,a_rel≈(2/7)a_平台,周期性回摆),
	# 只记录不设阈——"站在叶片中部 30s 不被动甩出"是计划的原文验收。
	var p1b: AnimatableBody3D = bodies[1]
	var local0: Vector3 = p1b.global_transform.affine_inverse() * ball.global_position
	var carry_t := 10.0 if fast else 30.0
	var tip_part: int = int(fixture["tip_speed_map"]["part"])
	var tip_body: Node3D = bodies[tip_part]
	var rel_drift := 0.0
	var ground2 := 0
	var maxv := 0.0
	var tip_max := 0.0
	var max_dv := 0.0        # 单帧速度突变(解算器爆冲探测)
	var max_dz := 0.0        # 单帧厚向坐标突变(隧穿探测;带符号,对称穿透 +4→−4 也抓得住)
	var prev_v: Vector3 = ball.linear_velocity
	var prev_z: float = local0.z
	# 叶尖测速:直接追踪 fixture 判定的峰速顶点(评审确认:"按质心距最远"非峰速点,低估 ~2.7%)
	var tipv := _v3(fixture["tip_speed_map"]["vertex"])
	var tip_prev: Vector3 = tip_body.global_transform * tipv
	var frames2 := int(carry_t * 60)
	for i in frames2:
		await physics_frame
		var lp: Vector3 = p1b.global_transform.affine_inverse() * ball.global_position
		rel_drift = maxf(rel_drift, (lp - local0).length())
		max_dz = maxf(max_dz, absf(lp.z - prev_z))
		prev_z = lp.z
		if ball.grounded:
			ground2 += 1
		maxv = maxf(maxv, ball.linear_velocity.length())
		max_dv = maxf(max_dv, (ball.linear_velocity - prev_v).length())
		prev_v = ball.linear_velocity
		var tip_now: Vector3 = tip_body.global_transform * tipv
		tip_max = maxf(tip_max, (tip_now - tip_prev).length() * 60.0)
		tip_prev = tip_now
	# 结束时是否仍在 P1 上:沿重力打射线(跨面射线判据,教训6)
	var end_hit := _ray(ball.global_position, ball.global_position + ball.gravity_dir * 8.0)
	var on_p1: bool = (not end_hit.is_empty()) and end_hit.collider == p1b
	_measure("S4 %.0fs:留在P1=%s | 平台系漂移 %.2fm(允许,周期回摆) | grounded %.1f%% | 峰速 %.2fm/s | 单帧Δv %.2f | 单帧Δz %.3f | 叶尖峰速 %.2fm/s"
			% [carry_t, str(on_p1), rel_drift, 100.0 * ground2 / frames2, maxv, max_dv, max_dz, tip_max])
	_check("S4a 携带:%.0fs 后仍在 P1 上(不被动甩出)且 grounded ≥ 85%%" % carry_t,
			on_p1 and ground2 >= int(frames2 * 0.85))
	_check("S4b 不穿透(厚向单帧突变 < 1m,无隧穿)", max_dz < 1.0)
	_check("S4c 不抖飞(峰速 < 15m/s 且单帧Δv < 6m/s)", maxv < 15.0 and max_dv < 6.0)
	_check("S4d 叶尖峰速 ≤ 10m/s(任务4 上限;Python 预测 %.2f)"
			% float(fixture["tip_speed_map"]["speed"]), tip_max <= 10.0)
	_measure("S4e 参数日志:原观感 8°/0.38Hz/14m → %.1fm/s;地图起步 8°/0.038Hz/14m → %.2fm/s"
			% [float(fixture["tip_speed_original"]["speed"]), tip_max])

	await _s5_scene_defaults()
	_finish(1, "任务2/3/4 + 场景默认态")

# ================= S5 · 场景默认形态(xizhe 反馈:×10 / 卷曲0.75 / 动态出生) =================
func _s5_scene_defaults() -> void:
	print("\n===== S5 场景默认形态(×10 / 卷曲0.75 / 出生贴模型) =====")
	scene.queue_free()
	await _steps(3)
	scene = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	skel = scene.get_node("Skeleton")
	ball = scene.get_node("Ball")
	ball.autopilot = true
	var bodies: Array = skel.get("part_bodies")
	var mscale: float = skel.get("model_scale")
	_measure("S5 实例参数:model_scale=%.0f curl_scale=%.2f f=%.3fHz bob=%.0fm"
			% [mscale, skel.get("curl_scale"), skel.get("freq_hz"), skel.get("bob_m")])

	# S5a 出生贴模型:启动 3s 内 grounded 且脚下=P1(反馈③:不悬空)
	await _steps(3 * 60)
	var hit := _ray(ball.global_position, ball.global_position + ball.gravity_dir * 20.0 * mscale)
	_check("S5a 出生即在模型上(3s 内 grounded 且脚下=P1)",
			ball.grounded and (not hit.is_empty()) and hit.collider == bodies[1])

	# S5b 动态复位:模型摆到任意相位后 R 复位,3s 内落回 P1(_spawn 每帧刷新)
	await _steps(5 * 60)
	ball.call("reset")
	await _steps(3 * 60)
	hit = _ray(ball.global_position, ball.global_position + ball.gravity_dir * 20.0 * mscale)
	_check("S5b 任意相位 R 复位后 3s 内落回 P1(复位点跟随模型)",
			ball.grounded and (not hit.is_empty()) and hit.collider == bodies[1])

	# S5c 携带与量级数据(×10 无叶尖上限——尺寸/节奏取舍归 xizhe,只如实上报)
	var p1b: AnimatableBody3D = bodies[1]
	var local0: Vector3 = p1b.global_transform.affine_inverse() * ball.global_position
	var carry_t := 10.0 if fast else 30.0
	var tipv := _v3(fixture["tip_speed_map"]["vertex"]) * mscale
	var tip_body: Node3D = bodies[int(fixture["tip_speed_map"]["part"])]
	var tip_prev: Vector3 = tip_body.global_transform * tipv
	var rel_drift := 0.0
	var ground_n := 0
	var maxv := 0.0
	var max_dv := 0.0
	var tip_max := 0.0
	var prev_v: Vector3 = ball.linear_velocity
	var frames := int(carry_t * 60)
	for i in frames:
		await physics_frame
		var lp: Vector3 = p1b.global_transform.affine_inverse() * ball.global_position
		rel_drift = maxf(rel_drift, (lp - local0).length())
		if ball.grounded:
			ground_n += 1
		maxv = maxf(maxv, ball.linear_velocity.length())
		max_dv = maxf(max_dv, (ball.linear_velocity - prev_v).length())
		prev_v = ball.linear_velocity
		var tip_now: Vector3 = tip_body.global_transform * tipv
		tip_max = maxf(tip_max, (tip_now - tip_prev).length() * 60.0)
		tip_prev = tip_now
	hit = _ray(ball.global_position, ball.global_position + ball.gravity_dir * 20.0 * mscale)
	var on_p1: bool = (not hit.is_empty()) and hit.collider == p1b
	_measure("S5c %.0fs:留在P1=%s | 平台系漂移 %.1fm(P1 叶面 1.7×2.1km) | grounded %.1f%% | 峰速 %.2fm/s | 单帧Δv %.2f | 叶尖峰速 %.1fm/s(设计数据,无上限断言)"
			% [carry_t, str(on_p1), rel_drift, 100.0 * ground_n / frames, maxv, max_dv, tip_max])
	_check("S5c ×10 携带:%.0fs 不被动甩出 P1 且 grounded ≥ 85%%" % carry_t,
			on_p1 and ground_n >= int(frames * 0.85))
	_check("S5d ×10 无爆冲(单帧Δv < 8m/s)", max_dv < 8.0)

# ================= 工具 =================
func _pose_matches(sample: Dictionary) -> bool:
	var bodies: Array = skel.get("part_bodies")
	var golden: Array = sample["bodies"]
	for i in bodies.size():
		var b: Node3D = bodies[i]
		var gp := _v3(golden[i]["pos"])
		var gq: Array = golden[i]["quat"]
		var q := Quaternion(float(gq[0]), float(gq[1]), float(gq[2]), float(gq[3]))
		var bq := b.transform.basis.get_rotation_quaternion()
		if (b.position - gp).length() > 1e-3:
			return false
		if absf(bq.dot(q)) < 1.0 - 1e-6:
			return false
	return true

func _scene_joint_angle(bodies: Array, k: int) -> float:
	# 与源 jointAngle 同式:qrel = qa⁻¹⊗qb,角 = 2·atan2(qrel.y, qrel.w)
	var qa := (bodies[k] as Node3D).transform.basis.get_rotation_quaternion()
	var qb := (bodies[k + 1] as Node3D).transform.basis.get_rotation_quaternion()
	var qrel := qa.inverse() * qb
	return 2.0 * atan2(qrel.y, qrel.w)

func _place_on(pos: Vector3, n: Vector3) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = -n
	ball.heading = Vector3(0, 0, 1)
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(25)

func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	q.hit_back_faces = false   # 外侧入射须命中=前面朝外,严格验绕序
	return (skel as Node3D).get_world_3d().direct_space_state.intersect_ray(q)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

var _data_cache: Dictionary = {}
func _json_faces(i: int) -> int:
	if _data_cache.is_empty():
		_data_cache = _load_json(DATA)
	return (_data_cache["parts"][i]["faces"] as Array).size()

func _load_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	return JSON.parse_string(f.get_as_text())

func _v3(a) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	print(("  ✓ " if ok else "  ✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)

func _finish(code_if_fail: int, tag: String) -> void:
	print("\n===== 骨架地图验收汇总(%s)=====" % tag)
	for line in report:
		print(line)
	print("硬失败 %d 项" % fails)
	quit(code_if_fail if fails > 0 else 0)
