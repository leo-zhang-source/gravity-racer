extends SceneTree
## 修复计划5.0/6.0 无头自检:加载主场景 → 等副本 → 断言 三轴统一U / 178格六向对称 /
## 距离渐显材质(近实远透) / 比例原则(最远层 3U > D_far)。
## 用法: <Godot> --headless --path . -s test/_verify_wrap.gd  (退出码 0=PASS)

func _initialize() -> void:
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	var ww = scene.get_node("WorldWrap")
	var geo = scene.get_node("Geometry")
	for i in 90:   # 等 _setup(1帧) + 副本(8帧 CSG bake),留余量
		await process_frame
	var U: float = ww.wrap_U
	var us: Vector3 = ww.unit_size
	var d_near: float = ww.fade_near_units * U
	var d_far: float = ww.fade_far_units * U
	var copies := []
	for c in ww.get_children():
		if c is MeshInstance3D and String(c.name).begins_with("Copy_"):
			copies.append(c)

	print("========= 修复计划6.0 无头自检 =========")
	print("wrap_U = %.1f m | 单元 = %s" % [U, str(us.snappedf(0.1))])
	print("D_near = %.1f m (%.1f×U) | D_far = %.1f m (%.1f×U)"
		% [d_near, ww.fade_near_units, d_far, ww.fade_far_units])
	print("副本数 = %d (期望 178 = 半径≤2 的124 + 六向第3层板54)" % copies.size())

	var ok := true
	# 三轴统一 U
	ok = _check(ok, absf(us.x - us.y) < 1.0 and absf(us.x - us.z) < 1.0,
		"三轴单元统一(±1m): %.1f/%.1f/%.1f" % [us.x, us.y, us.z])
	# 13.0:terminal_speed 45→90 → 3.0s 坠落全程加速段,U = ½·25·3² = 112.5(94.5 为旧终速值)
	ok = _check(ok, absf(U - 112.5) < 1.0, "U ≈ 112.5m(target_fall_time=3.0 + terminal 90 反推)")
	# 副本数
	ok = _check(ok, copies.size() == 178, "副本数 == 178")

	# 距离渐显材质
	if copies.size() > 0:
		var m = copies[0].material_override
		print("材质=%s fade_mode=%d min=%.1f max=%.1f"
			% [m.get_class(), m.distance_fade_mode, m.distance_fade_min_distance, m.distance_fade_max_distance])
		ok = _check(ok, m is StandardMaterial3D, "材质 StandardMaterial3D")
		ok = _check(ok, m.distance_fade_mode == BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER,
			"fade_mode == PIXEL_DITHER(2)")
		ok = _check(ok, absf(m.distance_fade_min_distance - d_far) < 0.1, "min_distance == D_far")
		ok = _check(ok, absf(m.distance_fade_max_distance - d_near) < 0.1, "max_distance == D_near")
		ok = _check(ok, m.distance_fade_min_distance > m.distance_fade_max_distance,
			"min>max(反向=近实远透)")
		var shared := true
		for c in copies:
			if c.material_override != m:
				shared = false
		ok = _check(ok, shared, "所有副本共享同一材质")

	# 比例原则:最远层 3U > D_far ⇒ 新副本在全透明区出生,永不 pop
	ok = _check(ok, 3.0 * U > d_far, "比例原则 最远层 3U(%.0f) > D_far(%.0f)" % [3.0 * U, d_far])

	# 结构:每个副本的整数格坐标
	var cellset := {}
	for c in copies:
		var cx := int(round((c.position.x - geo.global_position.x) / us.x))
		var cy := int(round((c.position.y - geo.global_position.y) / us.y))
		var cz := int(round((c.position.z - geo.global_position.z) / us.z))
		cellset["%d,%d,%d" % [cx, cy, cz]] = true
	# 六向第3层板中心(±3 轴)全在
	var axial_ok: bool = cellset.has("3,0,0") and cellset.has("-3,0,0") \
		and cellset.has("0,3,0") and cellset.has("0,-3,0") \
		and cellset.has("0,0,3") and cellset.has("0,0,-3")
	ok = _check(ok, axial_ok, "六向第3层板中心(±3 各轴)全在")
	# 切比雪夫半径≤2 全铺(124 格无洞)
	var r2_full := true
	var r2_count := 0
	for dx in [-2, -1, 0, 1, 2]:
		for dy in [-2, -1, 0, 1, 2]:
			for dz in [-2, -1, 0, 1, 2]:
				if dx == 0 and dy == 0 and dz == 0:
					continue
				r2_count += 1
				if not cellset.has("%d,%d,%d" % [dx, dy, dz]):
					r2_full = false
	ok = _check(ok, r2_full and r2_count == 124, "切比雪夫半径≤2 全铺(124 格无洞)")
	# 六向半空间副本数对称(所有方向观感一致的结构前提)
	var dir_counts := [0, 0, 0, 0, 0, 0]   # +X,-X,+Y,-Y,+Z,-Z
	for c in copies:
		var p: Vector3 = c.position - geo.global_position
		if p.x > 0.5 * us.x: dir_counts[0] += 1
		if p.x < -0.5 * us.x: dir_counts[1] += 1
		if p.y > 0.5 * us.y: dir_counts[2] += 1
		if p.y < -0.5 * us.y: dir_counts[3] += 1
		if p.z > 0.5 * us.z: dir_counts[4] += 1
		if p.z < -0.5 * us.z: dir_counts[5] += 1
	print("六向半空间副本数 [+X,-X,+Y,-Y,+Z,-Z] = %s" % str(dir_counts))
	var sym := true
	for v in dir_counts:
		if v != dir_counts[0]:
			sym = false
	ok = _check(ok, sym, "六向副本数对称(各方向相等)")

	print("========= 结果: %s =========" % ("PASS ✅" if ok else "FAIL ❌"))
	quit(0 if ok else 1)

func _check(prev: bool, cond: bool, label: String) -> bool:
	print("  [%s] %s" % ["✓" if cond else "✗", label])
	return prev and cond
