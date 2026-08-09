extends SceneTree
## 几何标准检查脚本(改进计划10.0·任务3 程序侧产出)。遍历游乐场 Geometry,硬校验拍板标准:
##   ①最小厚度 ≥7m(7×球直径,仅生成器件可精确校验);②可行驶 CSG 件 = 0(全退役,无例外面);
##   ③尖棱件 = 0(无解析法线的可行驶几何=尖棱)。
## 用法: <Godot> --headless --path . -s test/check_geometry_standard.gd   退出码 0=达标 1=未达标
## (重建前的旧场地必然未达标——本脚本是任务3重建的验收标尺,先行交付。)

func _initialize() -> void:
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	await process_frame
	await process_frame
	var geo := scene.get_node("Geometry") as Node3D

	var thin: Array[String] = []      # 厚度 <7m 的生成器件
	var csg_drivable: Array[String] = []
	var sharp: Array[String] = []
	var rounded_n := 0

	for node in root.get_tree().get_nodes_in_group("rounded_geo"):
		if not geo.is_ancestor_of(node):
			continue
		rounded_n += 1
		var sz: Vector3 = node.size
		var mn := minf(sz.x, minf(sz.y, sz.z))
		if mn < 7.0 - 0.001:
			thin.append("%s 最薄 %.2fm" % [node.name, mn])
	for node in geo.find_children("*", "CSGShape3D", true, false):
		var csg := node as CSGShape3D
		if not csg.use_collision or (csg.collision_layer & 1) == 0:
			continue
		csg_drivable.append(node.name)
		if not node.has_method("get_analytic_normal"):
			sharp.append(node.name + "(Box类尖棱)")

	print("========= 几何标准检查(10.0:厚度≥7m·无例外面·全圆角)=========")
	print("生成器件(rounded_geo)= %d" % rounded_n)
	print("① 厚度 <7m 的生成器件 = %d %s" % [thin.size(), str(thin) if thin.size() > 0 else ""])
	print("② 可行驶 CSG 件(应全退役)= %d %s" % [csg_drivable.size(), str(csg_drivable)])
	print("③ 尖棱可行驶件 = %d %s" % [sharp.size(), str(sharp)])
	var ok := thin.is_empty() and csg_drivable.is_empty() and sharp.is_empty()
	print("========= 结果: %s =========" % ("达标 ✅" if ok else "未达标(重建进行中为预期)"))
	quit(0 if ok else 1)
