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

@export var segments := 24:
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
