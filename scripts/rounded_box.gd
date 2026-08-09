@tool
extends StaticBody3D
## 圆角几何生成器 RoundedBox(改进计划10.0·任务1,设计变更4+2)。
## 参数直接产出:圆角长方体 mesh(6面+12四分之一圆柱棱+8八分之一球角)+ 凸包碰撞体
## + 解析法线。数学核心:圆角盒 = 内核盒(外形−2r)外扩 r 的 Minkowski 和,解析法线
## 一个公式覆盖面/棱/角且天然连续:normal = normalize(p − clamp(p, 内核min, 内核max))。
## 不做 CSG 后处理(碰撞体与解析法线难同步,已拍板弃)。
## ⚠️ 与 fillet_arc/rounded_beam 同一鸭子接口 get_analytic_normal——ball.gd 零改动即获得:
## 平滑重力跟随(圆滑体豁免凸棱判拒)+ 磁吸目标。挂节点组 "rounded_geo" 供 world_wrap
## 解析 AABB 与烘焙副本(计划任务2;组名为拍板标准)。
## 几何标准(重建后全场生效):一切可行驶件厚度 ≥7m、无例外面、无尖棱;
## 弧半径是关卡语言——大圆角安全翻越,小圆角高速甩出点(三档查表见 README 参数日志)。

@export var size := Vector3(7, 7, 20):    ## 外形尺寸(米);最小厚度标准 ≥7(检查脚本硬校验)
	set(v):
		size = v.clamp(Vector3.ONE * 0.2, Vector3.ONE * 500.0)
		_rebuild()
@export var corner_radius := 1.0:         ## 圆角半径(≤最短边一半时自动钳制)
	set(v):
		corner_radius = maxf(v, 0.02)
		_rebuild()
@export var segments := 16:               ## 每 90° 弧分段(棱);角用其半。16 时 7×7×20 约 1.4k tri
	set(v):
		segments = clampi(v, 4, 32)
		_rebuild()
@export var albedo := Color(0.62, 0.66, 0.72):   ## 件色(本体材质 + 副本烘焙顶点色都取它)
	set(v):
		albedo = v
		_rebuild()

var _h := Vector3.ZERO   # 内核半尺寸缓存(解析法线用)

func _ready() -> void:
	add_to_group("rounded_geo")
	collision_layer = 1
	_rebuild()

## 解析法线(SDF):世界点→本地,到内核盒最近点的径向,转回世界。
## 面区=面法线、棱区=圆柱径向、角区=球径向,同一公式,全表面连续。
## 球心陷入内核(深穿透退化)返回 ZERO → ball.gd 回退面片法线。
func get_analytic_normal(world_pos: Vector3) -> Vector3:
	var p := to_local(world_pos)
	var rad := p - p.clamp(-_h, _h)
	if rad.length_squared() < 1e-8:
		return Vector3.ZERO
	return (global_transform.basis * rad.normalized()).normalized()

## 局部凸曲率半径(10.0·甩出点分速机制):棱/角区(≥2 轴越出内核)= corner_radius,
## 面区 = 0(平面,无凸限)。ball.gd 据此算 v_esc(r):低速跟随可卷、高速按凸棱铁律飞出——
## "弧半径是关卡语言"的字面机制化。
func get_convex_radius(world_pos: Vector3) -> float:
	var p := to_local(world_pos)
	var over := 0
	for i in 3:
		if absf(p[i]) > _h[i] + 0.001:
			over += 1
	return corner_radius if over >= 2 else 0.0

func _rebuild() -> void:
	var r := minf(corner_radius, size[size.min_axis_index()] * 0.5 - 0.001)
	_h = size * 0.5 - Vector3.ONE * r
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts := PackedVector3Array()   # 凸包碰撞点(圆角盒本身是凸体,凸包=自身,Jolt 最稳)
	_gen_faces(st, r, pts)
	_gen_edges(st, r, pts)
	_gen_corners(st, r, pts)
	var mesh := st.commit()

	var mi := get_node_or_null("Mesh") as MeshInstance3D
	if mi == null:
		mi = MeshInstance3D.new()
		mi.name = "Mesh"
		add_child(mi)
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.roughness = 0.9
	mi.material_override = mat

	var cs := get_node_or_null("Col") as CollisionShape3D
	if cs == null:
		cs = CollisionShape3D.new()
		cs.name = "Col"
		add_child(cs)
	var hull := ConvexPolygonShape3D.new()
	hull.points = pts
	cs.shape = hull

## 四点四法线出一个 quad:按法线均值自校正绕向——消掉 8 卦限 × 12 棱的手工符号地狱
func _quad(st: SurfaceTool, p: Array, n: Array, pts: PackedVector3Array) -> void:
	var na: Vector3 = ((n[0] as Vector3) + (n[1] as Vector3) + (n[2] as Vector3) + (n[3] as Vector3)).normalized()
	var e1: Vector3 = (p[1] as Vector3) - (p[0] as Vector3)
	var e2: Vector3 = (p[2] as Vector3) - (p[0] as Vector3)
	var flip: bool = e1.cross(e2).dot(na) < 0.0
	var order := [0, 2, 1, 0, 3, 2] if flip else [0, 1, 2, 0, 2, 3]
	for i in order:
		st.set_normal(n[i])
		st.add_vertex(p[i])
	for v in p:
		pts.append(v)

func _gen_faces(st: SurfaceTool, r: float, pts: PackedVector3Array) -> void:
	for ax in 3:
		var u := (ax + 1) % 3
		var w := (ax + 2) % 3
		for s in [-1.0, 1.0]:
			var n := Vector3.ZERO
			n[ax] = s
			var p: Array = []
			for corner in [[-1, -1], [1, -1], [1, 1], [-1, 1]]:
				var q := n * (_h[ax] + r)
				q[u] = corner[0] * _h[u]
				q[w] = corner[1] * _h[w]
				p.append(q)
			_quad(st, p, [n, n, n, n], pts)

func _gen_edges(st: SurfaceTool, r: float, pts: PackedVector3Array) -> void:
	for ax in 3:                       # 棱沿 ax 轴走向
		var u := (ax + 1) % 3
		var w := (ax + 2) % 3
		for su in [-1.0, 1.0]:
			for sw in [-1.0, 1.0]:
				for i in segments:
					var t0 := PI * 0.5 * float(i) / float(segments)
					var t1 := PI * 0.5 * float(i + 1) / float(segments)
					var quad_p: Array = []
					var quad_n: Array = []
					for pair in [[t0, -1.0], [t1, -1.0], [t1, 1.0], [t0, 1.0]]:
						var d := Vector3.ZERO
						d[u] = su * cos(pair[0])
						d[w] = sw * sin(pair[0])
						var q := d * r
						q[u] += su * _h[u]
						q[w] += sw * _h[w]
						q[ax] = pair[1] * _h[ax]
						quad_p.append(q)
						quad_n.append(d)
					_quad(st, quad_p, quad_n, pts)

func _gen_corners(st: SurfaceTool, r: float, pts: PackedVector3Array) -> void:
	var nc := maxi(segments / 2, 3)   # 角网格用棱分段之半(视觉平滑靠解析顶点法线,面数省 4×)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var core := Vector3(sx * _h.x, sy * _h.y, sz * _h.z)
				for i in nc:
					for j in nc:
						var quad_p: Array = []
						var quad_n: Array = []
						for pair in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
							var psi := PI * 0.5 * float(pair[0]) / float(nc)   # 仰角(赤道→极)
							var phi := PI * 0.5 * float(pair[1]) / float(nc)   # 方位角
							var d := Vector3(sx * cos(psi) * cos(phi), sy * sin(psi), sz * cos(psi) * sin(phi))
							quad_p.append(core + d * r)
							quad_n.append(d)
						_quad(st, quad_p, quad_n, pts)
