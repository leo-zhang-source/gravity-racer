extends Node3D
## 循环空间(《Demo计划》§3"循环回环"):
## 1) 按场地包围盒+边距算出世界单元,注入球(球在 _integrate_forces 里瞬移回绕);
## 2) 生成 ±X/±Y/±Z 六个方向的视觉副本(无碰撞、调暗)——坠落时的瞄准信息来源。
##
## ⚠️ 水平边距必须小于球的直径(1m):副本之间的"缝"若宽于球,存在竖直掉穿一切的
## 无限坠落柱(违背 T_max)。垂直边距则刻意放大——它就是"坠落空窗"的主调节旋钮。

@export var geometry_path: NodePath
@export var ball_path: NodePath
@export var unit_margin := Vector3(0.6, 8.0, 0.6)  ## 世界单元 = 场地包围盒 + 此边距(米)
@export var copies_enabled := true                 ## 六向视觉副本开关
@export var copy_color := Color(0.30, 0.33, 0.40)  ## 副本统一材质色(暗于本体,配合雾)

var unit_size := Vector3.ZERO

func _ready() -> void:
	# CSG 要跑完一帧才有网格/包围盒,推迟两帧再初始化
	await get_tree().process_frame
	await get_tree().process_frame
	_setup()

func _setup() -> void:
	var geo := get_node(geometry_path) as Node3D
	var ball = get_node(ball_path)   # 动态类型:要写它的脚本属性
	var aabb := _merged_aabb(geo)
	unit_size = aabb.size + unit_margin
	ball.wrap_center = aabb.get_center()
	ball.wrap_half = unit_size * 0.5
	if copies_enabled:
		_spawn_copies(geo)

func _merged_aabb(geo: Node3D) -> AABB:
	var result := AABB()
	var first := true
	for v in geo.find_children("*", "VisualInstance3D", true, false):
		var b: AABB = v.global_transform * (v as VisualInstance3D).get_aabb()
		result = b if first else result.merge(b)
		first = false
	return result

func _spawn_copies(geo: Node3D) -> void:
	var dark := StandardMaterial3D.new()
	dark.albedo_color = copy_color
	dark.roughness = 1.0
	for ax in 3:
		for s in [-1.0, 1.0]:
			var copy := geo.duplicate() as Node3D
			copy.name = "Copy_%s%s" % [["X", "Y", "Z"][ax], "+" if s > 0.0 else "-"]
			add_child(copy)
			var off := Vector3.ZERO
			off[ax] = unit_size[ax] * s
			copy.global_position = geo.global_position + off
			for shape in copy.find_children("*", "CSGShape3D", true, false):
				shape.use_collision = false
				shape.material_override = dark
				shape.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
