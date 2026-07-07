extends Node3D
## 循环空间(问题清单 #2/#3):
## 1) 按场地包围盒+边距算世界单元,注入球(球在 _integrate_forces 里瞬移回绕);
## 2) 生成 ±X/±Y/±Z 视觉副本(无碰撞、调暗)——坠落瞄准的信息来源,瞬移隐形的前提。
##
## ⚠️ 包围盒必须从 CSG 节点定义解析计算(Box=size,Polygon=顶点×depth),
## 不能用 get_aabb():正常游戏启动时 CSG 网格未必烘焙完,拿到空 AABB 会让
## 世界单元退化成边距大小——回环边界切进场地(计数狂涨)、副本叠在原场地上
## (画面变"滑板公园")、天空无副本。2026-07-05 录屏的 #2/#3/#6 全是这一个根因。
##
## ⚠️ 水平边距必须小于球的直径(1m):副本间缝隙若宽于球,会形成竖直方向
## 掉穿一切的无限坠落柱(违背 T_max)。垂直边距是"坠落空窗"的主调节旋钮。

@export var geometry_path: NodePath
@export var ball_path: NodePath
## 水平边距(米):前后左右缝隙,越大坠落时四周世界越有"远处感"。
## ⚠️ 一旦 >球径(1m),副本间会出现竖直贯通空柱——须配合 ball.gd 的 AFK 救援(T4)。
@export var unit_margin := Vector3(20.0, 8.0, 18.0)
## 目标跨单元坠落时长(秒):>0 时据此反推垂直间距(T2)。3.0–4.0 是验收带;
## 场地内部的台阶/沟壑短掉落不受影响(它们不穿整个单元)。0=用 unit_margin.y 固定值。
@export var target_fall_time := 3.2
@export var copies_enabled := true                 ## 视觉副本开关
@export_range(1, 3) var copy_layers_v := 2         ## 竖直(世界Y)副本层数:坠落纵深感
@export_range(1, 3) var copy_layers_h := 1         ## 水平(X/Z)副本层数:环顾远景,控制节点数
## 副本与本体逐面同色(顶点色烘焙),远层靠环境雾融入背景——这是瞬移无缝(球从本体
## 旁送到副本旁地面不跳色)+ 消除远层 pop 的前提(修复计划4.0)。

var unit_size := Vector3.ZERO

func _ready() -> void:
	# 等一帧让所有节点进树、全局变换就绪(包围盒计算不依赖 CSG 烘焙)
	await get_tree().process_frame
	_setup()

func _setup() -> void:
	var geo := get_node(geometry_path) as Node3D
	var ball = get_node(ball_path)   # 动态类型:要写它的脚本属性
	var aabb := _merged_aabb(geo)
	if aabb.size.x < 4.0 or aabb.size.y < 0.5 or aabb.size.z < 4.0:
		push_error("WorldWrap:场地包围盒异常 %s——回环与副本已禁用,检查 Geometry 内容" % aabb)
		return
	# T2:垂直单元高 = 目标坠落时长反推的坠落距离;边距 = 该高度 − 场地自身高
	var margin_y := unit_margin.y
	if target_fall_time > 0.0:
		var fall_h := _fall_height(target_fall_time, ball.g_strength, ball.terminal_speed)
		margin_y = maxf(fall_h - aabb.size.y, 2.0)
	unit_size = aabb.size + Vector3(unit_margin.x, margin_y, unit_margin.z)
	ball.wrap_center = aabb.get_center()
	ball.wrap_half = unit_size * 0.5
	ball.rescue_center = ball.wrap_center   # 空柱救援(T4)的漂移目标 = 场地中心
	print("WorldWrap:场地=%s 单元=%s 跨单元坠落≈%.1fs"
		% [aabb.size.snappedf(0.1), unit_size.snappedf(0.1),
		_fall_time(unit_size.y, ball.g_strength, ball.terminal_speed)])
	if copies_enabled:
		# 副本 mesh 靠 CSG.bake_static_mesh(),需等 CSG 求值完(启动早期返回空);
		# wrap 注入已在上面完成、不依赖它,副本晚几帧出现无碍
		for i in 8:
			await get_tree().process_frame
		_spawn_copies(geo)

## 自由落体距离(重力 g、终速 term):加速段抛物线,到终速后匀速
func _fall_height(t: float, g: float, term: float) -> float:
	var t_term := term / g
	if t <= t_term:
		return 0.5 * g * t * t
	return 0.5 * g * t_term * t_term + term * (t - t_term)

## _fall_height 的反函数(给定坠落距离求时长,仅日志用)
func _fall_time(h: float, g: float, term: float) -> float:
	var t_term := term / g
	var h_term := 0.5 * g * t_term * t_term
	if h <= h_term:
		return sqrt(2.0 * h / g)
	return t_term + (h - h_term) / term

## 从 CSG 节点定义解析包围盒(确定性,不等烘焙);未知类型回退 get_aabb()
func _merged_aabb(geo: Node3D) -> AABB:
	var result := AABB()
	var first := true
	for node in geo.find_children("*", "CSGShape3D", true, false):
		var local: AABB
		if node is CSGBox3D:
			local = AABB(-(node as CSGBox3D).size * 0.5, (node as CSGBox3D).size)
		elif node is CSGPolygon3D:
			var poly := node as CSGPolygon3D
			if poly.polygon.is_empty():
				continue
			var mn := Vector2(INF, INF)
			var mx := Vector2(-INF, -INF)
			for p in poly.polygon:
				mn = mn.min(p)
				mx = mx.max(p)
			# MODE_DEPTH 沿本地 −Z 挤出:局部盒 z∈[−depth,0](与 build_playground 摆放约定配对,
			# 改任何一处极性必须两处同改,否则单元会朝挤出反方向多算 depth 米)
			local = AABB(Vector3(mn.x, mn.y, -poly.depth), Vector3(mx.x - mn.x, mx.y - mn.y, poly.depth))
		else:
			local = (node as GeometryInstance3D).get_aabb()
			if local.size.length_squared() < 1e-6:
				push_warning("WorldWrap:%s 包围盒为空(未烘焙?),已跳过" % node.name)
				continue
		var b: AABB = (node as Node3D).global_transform * local
		result = b if first else result.merge(b)
		first = false
	return result

func _spawn_copies(geo: Node3D) -> void:
	# T1:副本用烘焙合并 Mesh 的实例(MeshInstance3D 共享同一 mesh 资源),不再 duplicate
	# 整棵 CSG 树——CSG 实时求值极贵,层数一加节点数/帧耗爆炸。烘焙后加层才加得起。
	# ⚠️ 副本必须与本体视觉完全一致(顶点色 = 本体各面色),否则瞬移把球从本体旁送到
	# 副本旁时地面颜色跳变=穿帮(修复计划4.0 codex 发现的"白色平台突现")。
	var mesh := _bake_combined_mesh(geo)
	if mesh == null:
		push_warning("WorldWrap:副本 mesh 烘焙为空,跳过副本(CSG 未烘焙完?)")
		return
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true   # 显示烘焙进 mesh 的本体各面色
	mat.roughness = 1.0
	for cell in _copy_cells():
		var mi := MeshInstance3D.new()
		mi.name = "Copy_%+d%+d%+d" % [int(cell.x), int(cell.y), int(cell.z)]
		mi.mesh = mesh                                   # 共享同一 mesh 资源
		mi.position = geo.global_position + cell * unit_size
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = mat                        # 所有副本同一材质=与本体一致
		add_child(mi)

## 副本单元格集合:第1层 26 邻域全铺(对角无缝),竖直/水平各按层数加深,
## 竖直加层补 3×3 斜邻格(坠落斜视角不留空洞)
func _copy_cells() -> Array:
	var cells := []
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				if dx != 0 or dy != 0 or dz != 0:
					cells.append(Vector3(dx, dy, dz))
	for layer in range(2, copy_layers_v + 1):
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				cells.append(Vector3(dx, layer, dz))
				cells.append(Vector3(dx, -layer, dz))
	for layer in range(2, copy_layers_h + 1):
		for ax in [0, 2]:
			for s in [-1.0, 1.0]:
				var c := Vector3.ZERO
				c[ax] = s * layer
				cells.append(c)
	return cells

## 把 Geometry 下所有 CSG 烘焙的静态 mesh 合并成一份 ArrayMesh(相对 geo 局部坐标),
## 顶点色 = 各 CSG 的 material.albedo_color(让副本与本体逐面同色)
func _bake_combined_mesh(geo: Node3D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var geo_inv := geo.global_transform.affine_inverse()
	var any := false
	for csg in geo.find_children("*", "CSGShape3D", true, false):
		var baked: ArrayMesh = (csg as CSGShape3D).bake_static_mesh()
		if baked == null or baked.get_surface_count() == 0:
			continue
		var col := Color(0.6, 0.6, 0.6)
		var csg_mat = (csg as CSGShape3D).material
		if csg_mat is StandardMaterial3D:
			col = (csg_mat as StandardMaterial3D).albedo_color
		var xform := geo_inv * (csg as Node3D).global_transform
		for s in baked.get_surface_count():
			var arr := baked.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var norms = arr[Mesh.ARRAY_NORMAL]   # 可能为 null(弱类型判空)
			var idx = arr[Mesh.ARRAY_INDEX]      # 可能为 null
			var has_n: bool = norms != null and norms.size() == verts.size()
			if idx != null and idx.size() > 0:
				for ii in idx:
					st.set_color(col)
					if has_n:
						st.set_normal((xform.basis * norms[ii]).normalized())
					st.add_vertex(xform * verts[ii])
			else:
				for vi in verts.size():
					st.set_color(col)
					if has_n:
						st.set_normal((xform.basis * norms[vi]).normalized())
					st.add_vertex(xform * verts[vi])
		any = true
	return st.commit() if any else null
