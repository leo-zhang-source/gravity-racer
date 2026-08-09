@tool
extends CSGPolygon3D
## 凹角过渡弧(四分之一圆角)——"撞墙=拐弯上墙"的几何载体。
## 本地坐标约定:+X = 离墙方向(沿地面),+Y = 上。
## ⚠️ CSGPolygon3D MODE_DEPTH 沿本地 −Z 挤出 depth 米(烘焙顶点 z∈[−depth,0])。
## radius 就是《设计计划书》附录 #2 的过渡弧半径,直接在 Inspector 上调、立即重建。

@export var radius := 1.5:
	set(v):
		radius = maxf(v, 0.05)
		_rebuild()

## 修复计划8.0:24→96。弦-圆垂距 ∝ R/segments²,24 片时 R3.0 弧的弦节点会让 16 m/s 的球
## 规律性微脱离(实测兜底恒6次/趟),0.8g 内的接触吸附按不住几何性的坑;96 片垂距÷16,
## A段 12.5 即可全程贴地(7.0 计划授权的退路,碰撞面数仍是小数目,三块弧共 ~600 tri)。
@export var segments := 96:
	set(v):
		segments = clampi(v, 4, 96)
		_rebuild()

func _ready() -> void:
	_rebuild()

func _rebuild() -> void:
	var pts := PackedVector2Array()
	pts.append(Vector2.ZERO)               # 凹角原点(墙脚)
	pts.append(Vector2(radius, 0.0))       # 地面上的起弧点
	# 弧:从地面 (R,0) 卷到墙面 (0,R),圆心 (R,R)
	for i in range(1, segments + 1):
		var th := -PI * 0.5 - (PI * 0.5) * float(i) / float(segments)
		pts.append(Vector2(radius + radius * cos(th), radius + radius * sin(th)))
	polygon = pts
	smooth_faces = true   # 修复计划7.0 · T3:弧面平滑着色(CSG 顶点法线平均),消灯光下的棱线

## 修复计划7.0 · T1:弧面解析法线(平滑,取代 24 面片的 3.75° 台阶,任何速度都连续)。
## 圆心轴在本地 (radius, radius) 沿 Z 向;把世界点变换到本地,取"轴→点"的径向,凹弧表面
## 法线 = −径向(指向圆心轴),再转回世界。⚠️ 符号最终由调用方(ball.gd)对齐面片法线兜底,
## 故凹/凸弧、任何朝向都稳;退化(球恰在轴上)返回零向量,调用方自动回退面片法线。
func get_analytic_normal(world_pos: Vector3) -> Vector3:
	var p := to_local(world_pos)
	# 径向(圆心轴→点)。凹弧有效扇区 = bx≤R 且 by≤R(圆心 (R,R),弧从 (R,0) 扫到 (0,R))。
	# ⚠️ 两分量钳到 ≤0:出扇区时(入弧一刻球心在 bx>R、出弧一刻 by>R)钳到边界法线
	# (+Y 地面 / +X 墙面)与相邻平面连续。不钳则入弧径向朝错侧、法线反甩 ~4°(实测尖峰根因)。
	var radial := Vector2(minf(p.x - radius, 0.0), minf(p.y - radius, 0.0))
	if radial.length_squared() < 1e-8:
		return Vector3.ZERO
	var n_local := -radial.normalized()                 # 凹弧:表面法线指向圆心轴
	return (global_transform.basis * Vector3(n_local.x, n_local.y, 0.0)).normalized()
