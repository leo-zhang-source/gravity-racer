@tool
extends CSGPolygon3D
## 全圆角横梁(改进计划9.0·任务4=变更4前哨):跑道形/圆角矩形截面沿本地 −Z 挤出,
## 四条长棱全倒圆——低速被磁吸着连续卷过棱(重力平滑翻转),高速离心挣脱
## (v_esc=√((g·cosθ+a_mag)·r_球心)),首次可玩的"变更1+4"目标体验。
## 凸圆角解析法线 = 截面内到"核心盒"(尺寸减圆角)最近点的径向:圆角区=圆弧径向、
## 平面区=面法线,全截面连续无棱。端盖区回退面片法线(返回 ZERO,ball.gd 钩子自动兜底)。
## ⚠️ 与 fillet_arc 同一鸭子接口 get_analytic_normal(ball.gd 用 has_method 判定,零改动)。

@export var beam_width := 3.0:      ## 截面宽(本地X;摆放后=世界Z向)
	set(v):
		beam_width = maxf(v, 0.2)
		_rebuild()
@export var beam_height := 2.0:     ## 截面高(本地Y=世界Y)
	set(v):
		beam_height = maxf(v, 0.2)
		_rebuild()
@export var corner_radius := 1.0:   ## 圆角半径(≤min(宽,高)/2 时自动钳制)
	set(v):
		corner_radius = maxf(v, 0.05)
		_rebuild()
@export var arc_segments := 24:     ## 每个圆角的面片数(碰撞;着色由 smooth_faces 平滑)
	set(v):
		arc_segments = clampi(v, 4, 64)
		_rebuild()

func _ready() -> void:
	_rebuild()

func _rebuild() -> void:
	var r := minf(corner_radius, minf(beam_width, beam_height) * 0.5)
	var hx := beam_width * 0.5 - r    # 核心盒半宽(=0 时该向全圆)
	var hy := beam_height * 0.5 - r
	var pts := PackedVector2Array()
	# 四个圆角圆心与其弧段起始角(CCW):右下(-90°→0)、右上(0→90°)、左上(90→180°)、左下(180→270°)
	var corners := [
		[Vector2(hx, -hy), -PI * 0.5], [Vector2(hx, hy), 0.0],
		[Vector2(-hx, hy), PI * 0.5], [Vector2(-hx, -hy), PI],
	]
	for c in corners:
		var center: Vector2 = c[0]
		var a0: float = c[1]
		for i in range(arc_segments + 1):
			var th := a0 + (PI * 0.5) * float(i) / float(arc_segments)
			pts.append(center + Vector2(cos(th), sin(th)) * r)
	polygon = pts

## 局部凸曲率半径(10.0 甩出点分速机制;见 rounded_box 同名接口)
func get_convex_radius(world_pos: Vector3) -> float:
	var p := to_local(world_pos)
	var r := minf(corner_radius, minf(beam_width, beam_height) * 0.5)
	var hx := beam_width * 0.5 - r
	var hy := beam_height * 0.5 - r
	var over := 0
	if absf(p.x) > hx + 0.001: over += 1
	if absf(p.y) > hy + 0.001: over += 1
	return r if over >= 2 else 0.0

## 凸圆角解析法线:世界点→本地,截面 XY 到核心盒最近点的径向(向外),转回世界。
## 端盖区(z 出挤出范围)返回 ZERO → ball.gd 回退面片法线。
func get_analytic_normal(world_pos: Vector3) -> Vector3:
	var p := to_local(world_pos)
	if p.z > 0.2 or p.z < -depth - 0.2:
		return Vector3.ZERO
	var r := minf(corner_radius, minf(beam_width, beam_height) * 0.5)
	var hx := beam_width * 0.5 - r
	var hy := beam_height * 0.5 - r
	var radial := Vector2(p.x - clampf(p.x, -hx, hx), p.y - clampf(p.y, -hy, hy))
	if radial.length_squared() < 1e-8:
		return Vector3.ZERO   # 球心在核心盒内(深穿透退化):回退面片
	var n := radial.normalized()
	return (global_transform.basis * Vector3(n.x, n.y, 0.0)).normalized()
