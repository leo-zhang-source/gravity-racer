extends MeshInstance3D
## 调试可视化(问题清单 #7):
## - 品红 3D 箭头:从球心指向当前重力方向(不随球滚动旋转)
## - 绿色标记环:贴面时画在接触面上,垂直于重力——一眼看出"现在贴的是哪个面"
## 顶点用全局坐标,本节点必须保持在原点、不设变换。

@export var ball_path: NodePath
@export var enabled := true

var _ball
var _im := ImmediateMesh.new()

func _ready() -> void:
	_ball = get_node_or_null(ball_path)
	mesh = _im
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.no_depth_test = true   # 调试线透视几何,永远可见
	material_override = m
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _process(_dt: float) -> void:
	_im.clear_surfaces()
	if not enabled or _ball == null:
		return
	var bp: Vector3 = _ball.global_position
	var g: Vector3 = _ball.gravity_dir
	var a: Vector3 = _ball.heading
	var b: Vector3 = g.cross(a)
	if b.length_squared() < 1e-4:
		b = g.cross(Vector3.RIGHT if absf(g.x) < 0.9 else Vector3.UP)
	b = b.normalized()

	_im.surface_begin(Mesh.PRIMITIVE_LINES)
	# 重力箭头(品红):悬在球外侧,箭头指向接触点方向(杆不埋进几何里)
	var col := Color(1.0, 0.2, 0.8)
	var tip := bp + g * 0.45
	_seg(bp - g * 1.6, tip, col)
	_seg(tip, tip - g * 0.35 + a * 0.22, col)
	_seg(tip, tip - g * 0.35 - a * 0.22, col)
	_seg(tip, tip - g * 0.35 + b * 0.22, col)
	_seg(tip, tip - g * 0.35 - b * 0.22, col)
	# 接触面标记环(绿)
	if _ball.grounded:
		var c: Vector3 = bp + g * 0.5
		var green := Color(0.2, 1.0, 0.3)
		var prev := c + a * 0.8
		for i in range(1, 25):
			var th := TAU * float(i) / 24.0
			var p := c + (a * cos(th) + b * sin(th)) * 0.8
			_seg(prev, p, green)
			prev = p
	_im.surface_end()

func _seg(from: Vector3, to: Vector3, col: Color) -> void:
	_im.surface_set_color(col)
	_im.surface_add_vertex(from)
	_im.surface_set_color(col)
	_im.surface_add_vertex(to)
