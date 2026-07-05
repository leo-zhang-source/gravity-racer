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
@export var unit_margin := Vector3(0.6, 8.0, 0.6)  ## 世界单元 = 场地包围盒 + 此边距(米)
@export var copies_enabled := true                 ## 视觉副本开关
@export_range(1, 2) var copy_layers := 1           ## 副本层数(1=六邻,2=再加一圈)
@export var copy_color := Color(0.30, 0.33, 0.40)  ## 副本统一材质色(暗于本体,配合雾)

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
	unit_size = aabb.size + unit_margin
	ball.wrap_center = aabb.get_center()
	ball.wrap_half = unit_size * 0.5
	print("WorldWrap:场地AABB位置=%s 尺寸=%s → 世界单元=%s"
		% [aabb.position.snappedf(0.1), aabb.size.snappedf(0.1), unit_size.snappedf(0.1)])
	if copies_enabled:
		_spawn_copies(geo)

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
	var dark := StandardMaterial3D.new()
	dark.albedo_color = copy_color
	dark.roughness = 1.0
	# 第一层:26 邻域全铺——只铺 ±轴向 6 个的话,从场地角落斜向飞出/坠落时
	# 视线里的对角格是空的,瞬移前后画面不一致(§3 自查点 1 穿帮)
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				if dx == 0 and dy == 0 and dz == 0:
					continue
				_spawn_copy(geo, dark, Vector3(dx, dy, dz))
	# 更远层只铺轴向(顺长视线方向),控制节点数量
	for layer in range(2, copy_layers + 1):
		for ax in 3:
			for s in [-1.0, 1.0]:
				var cell := Vector3.ZERO
				cell[ax] = s * layer
				_spawn_copy(geo, dark, cell)

func _spawn_copy(geo: Node3D, dark: Material, cell: Vector3) -> void:
	var copy := geo.duplicate() as Node3D
	copy.name = "Copy_%+d%+d%+d" % [int(cell.x), int(cell.y), int(cell.z)]
	add_child(copy)
	copy.global_position = geo.global_position + cell * unit_size
	for shape in copy.find_children("*", "CSGShape3D", true, false):
		shape.use_collision = false
		shape.material_override = dark
		shape.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
