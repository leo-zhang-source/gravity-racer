extends Node3D
## 改进计划11.0 任务2+3:机械平衡骨架地图——建体 + 运动学行波驱动。
## 数据源 assets/skeleton/skeleton_data.json(tools/extract_skeleton.py 产出,场景系米制)。
##
## 任务2:_ready 按 JSON 建 11 个 AnimatableBody3D(网格+trimesh 碰撞+逐件 hex 材质),
##   curl 初始角摆位(wave_enabled=false 时恒为 base 角静止位形)。
## 任务3:每物理帧 FK 复刻源 render.js 默认预设:
##   θ_k(t) = base_k + amp·sin(2πf·t − dphase·k)(沿链累积),头部 bob=bob_m·sin(2πf·t),
##   挂架定向 headQuat = Rz(−tilt)⊗Rx(roll)。
##   确定性:t = 整数帧计数 × 固定步长(单次乘法,无累加漂移)。
##
## 坐标:FK 在本节点局部空间算(=源场景系);整个骨架可在编辑器里随本节点挪动/旋转。
## ⚠️ 绕序:JSON faces 为 three.js CCW 外向;Godot 前面=顺时针,建面时反转为 (a,c,b),
##   法线按源绕序显式计算((b−a)×(c−a),外向),flat shading 复刻源 flatShading。

@export_file("*.json") var data_path := "res://assets/skeleton/skeleton_data.json"

@export_group("形态(xizhe 反馈 2026-07-11;脚本默认=源观感基准,地图值在场景实例上)")
@export var curl_scale := 1.0    ## 卷曲程度(×base 初始角;1=原版全卷,0.75=舒展一点,0=平铺)
@export var model_scale := 1.0   ## 整体缩放(×JSON 几何;场景=10 → 最大叶片 1.7×2.1km)
@export var ball_path: NodePath  ## 指定球后:出生贴 P1 当前叶面,并每帧刷新 R 复位点(不悬空)

@export_group("行波(脚本默认=原观感;地图可玩值存在场景实例上,见 README 参数日志)")
@export var wave_enabled := true    ## false=按 base 角静止摆位(任务2 静态验收形态)
@export var amp_deg := 8.0          ## 行波幅度°(原观感 8)
@export var freq_hz := 0.38         ## 行波频率 Hz(原观感 0.38,周期≈2.63s)
@export var dphase := 0.55          ## 相位差 rad/节
@export var bob_m := 14.0           ## 头部竖直浮动幅度 m(原观感 10mm×1400=14)
@export var tilt_deg := 32.0        ## 挂架倾角°(绕场景 Z 轴 −tilt)
@export var roll_deg := 90.0        ## 挂架滚转°(绕场景 X 轴;90°=叶片转平可行驶)

@export_group("碰撞")
@export var collision_as_box := false  ## 兜底(任务2"不过怎么办"):trimesh 上球抖动时换扁盒

const MAT_ROUGHNESS := 0.55   # 源 MeshStandardMaterial roughness
const MAT_METALLIC := 0.1     # 源 metalness

var part_bodies: Array = []       # [AnimatableBody3D] × 11
var part_colors: Array = []       # [Color] × 11
var _stands: Array = []           # 逐件顶面材料内站点(局部 Vector3)
var _base: Array = []             # 10 铰初始角 rad
var _ra: Array = []               # anchor − com_parent(局部静止位形差,Vector3)
var _rb: Array = []               # anchor − com_child
var _parents: Array = []          # 铰 k 的父件下标
var _clamp_world := Vector3.ZERO  # 钳位点(挂架悬点)
var _clamp_local := Vector3.ZERO  # 钳位点 − com0
var _frame := 0                   # 整数物理帧计数(确定性时基)
var _step := 1.0 / 60.0
var _ball: Node3D = null          # ball_path 解析缓存
var _last_pos: Array = []         # apply_pose 计算出的位姿缓存(本节点局部)——
var _last_q: Array = []           # ⚠️ 读它,别读 body.global_transform:sync_to_physics 体在
#                                   物理帧外(含 _ready)读回=物理提交态,_ready 时是恒等!


func _ready() -> void:
	_step = 1.0 / float(Engine.physics_ticks_per_second)
	_build()
	_ball = get_node_or_null(ball_path) as Node3D
	# 出生相位:t=0 恰是 bob 与 J0 速度峰值(sin 零点斜率最大),叶片会以数十 m/s 拍飞
	# 悬空出生的球(实测 60m/s 弹飞)。P1 的两个运动源(bob、J0)同相位,取四分之一
	# 周期处开波 ⇒ P1 瞬时静止,出生安稳贴面;波形轨迹与源逐点相同,只是起始瞬间不同。
	if _ball != null and wave_enabled and freq_hz > 0.0:
		_frame = int(round(0.25 / freq_hz / _step))
	apply_pose(time_now())
	_place_ball()


func time_now() -> float:
	return _frame * _step


func _physics_process(_dt: float) -> void:
	_frame += 1
	apply_pose(time_now())
	_refresh_ball_spawn()


## 当前铰角(行波关时=base_k×curl_scale)
func joint_theta(k: int, t: float = -1.0) -> float:
	var base: float = _base[k] * curl_scale
	if t < 0.0:
		t = time_now()
	if not wave_enabled:
		return base
	return base + deg_to_rad(amp_deg) * sin(TAU * freq_hz * t - dphase * k)


## FK:按源 setPose/setTilt 语义摆全部 11 件(本节点局部空间)
func apply_pose(t: float) -> void:
	var qh := Quaternion(Vector3(0, 0, 1), -deg_to_rad(tilt_deg)) \
			* Quaternion(Vector3(1, 0, 0), deg_to_rad(roll_deg))
	var bob := bob_m * sin(TAU * freq_hz * t) if wave_enabled else 0.0
	var poses_pos: Array = []
	var poses_q: Array = []
	poses_pos.resize(part_bodies.size())
	poses_q.resize(part_bodies.size())
	poses_pos[0] = _clamp_world + Vector3(0, bob, 0) - qh * _clamp_local
	poses_q[0] = qh
	for k in _ra.size():
		var pi: int = _parents[k]
		var pa: Vector3 = poses_pos[pi] + (poses_q[pi] as Quaternion) * (_ra[k] as Vector3)
		var qb: Quaternion = (poses_q[pi] as Quaternion) \
				* Quaternion(Vector3.UP, joint_theta(k, t))
		poses_q[k + 1] = qb
		poses_pos[k + 1] = pa - qb * (_rb[k] as Vector3)
	for i in part_bodies.size():
		(part_bodies[i] as AnimatableBody3D).transform = \
				Transform3D(Basis(poses_q[i] as Quaternion), poses_pos[i] as Vector3)
	_last_pos = poses_pos
	_last_q = poses_q


## 叶片 i 顶面上的出生/落点参考:返回 [世界坐标点, 世界法线](供测试/摆球)。
## 站点用 JSON stand(顶面材料内点)——⚠️ com 列可能悬在月牙叶的材料空洞上。
func part_surface(i: int, offset_along_normal: float) -> Array:
	# 用 FK 位姿缓存而非 body.global_transform(见 _last_pos 注:_ready 时体读回是恒等)
	var xf := global_transform * Transform3D(Basis(_last_q[i] as Quaternion), _last_pos[i] as Vector3)
	var n: Vector3 = xf.basis * Vector3(0, 0, 1)  # 局部厚度轴=场景Z
	var stand: Vector3 = _stands[i]
	if n.y < 0.0:
		n = -n
		stand.z = -stand.z   # 等厚挤出体:±Z 面足印相同
	return [xf * stand + n * offset_along_normal, n]


# ―――― 球出生/复位贴面(xizhe 反馈③:刷新位置固定在模型上,不悬空) ――――
const BALL_SPAWN_CLEARANCE := 0.65   # 球半径 0.5 + 0.15 余量

## 场景启动:把球直接摆上 P1 当前叶面(在 Ball._ready 捕获 _spawn 之前,故被如实捕获)
func _place_ball() -> void:
	if _ball == null or part_bodies.is_empty():
		return
	var sn := part_surface(1, BALL_SPAWN_CLEARANCE)
	_ball.global_position = sn[0]
	_ball.set("gravity_dir", -(sn[1] as Vector3))
	_ball.set("heading", Vector3(0, 0, 1))
	_refresh_ball_spawn()

## 每物理帧把球的复位点刷到叶面当前位姿:R 键任何时刻按下都落回"模型上"。
## 同时刷出生点速度(帧差):复位的球随面同速——×10 尺度叶面任意相位 30~45 m/s,
## 静止出生追不上退行的面(实测 2.5s 甩开 56m,B 场 10m 射程 0.3s 即被拉出)。
var _prev_spawn_pos := Vector3.ZERO
var _have_prev_spawn := false

func _refresh_ball_spawn() -> void:
	if _ball == null or part_bodies.is_empty():
		return
	var sn := part_surface(1, BALL_SPAWN_CLEARANCE)
	var pos := sn[0] as Vector3
	_ball.set("_spawn", Transform3D(Basis.IDENTITY, pos))
	_ball.set("_spawn_gravity", -(sn[1] as Vector3))
	if _have_prev_spawn:
		_ball.set("_spawn_velocity", (pos - _prev_spawn_pos) / _step)
	_prev_spawn_pos = pos
	_have_prev_spawn = true


# ―――― 建体(任务2) ――――
func _build() -> void:
	var f := FileAccess.open(data_path, FileAccess.READ)
	if f == null:
		push_error("skeleton_wave: 打不开 %s——先跑 tools/extract_skeleton.py" % data_path)
		return
	var data: Dictionary = JSON.parse_string(f.get_as_text())
	var parts: Array = data["parts"]
	var joints: Array = data["joints"]
	var wave: Dictionary = data["wave"]

	_base.clear()
	for a in wave["base"]:
		_base.append(float(a))
	# 全部几何量 ×model_scale(JSON 存 1:1400 基准;角度/频率量不缩)
	_clamp_world = _gv(wave["clamp_world"])
	_clamp_local = _clamp_world - _gv(parts[0]["com"])
	_ra.clear()
	_rb.clear()
	_parents.clear()
	for j in joints:
		var anchor := _gv(j["anchor"])
		_parents.append(int(j["parent"]))
		_ra.append(anchor - _gv(parts[int(j["parent"])]["com"]))
		_rb.append(anchor - _gv(parts[int(j["child"])]["com"]))

	part_bodies.clear()
	part_colors.clear()
	_stands.clear()
	for i in parts.size():
		var p: Dictionary = parts[i]
		var col := Color(String(p["color"]))
		part_colors.append(col)
		_stands.append(_gv(p["stand"]))
		var body := AnimatableBody3D.new()
		body.name = String(p["name"])
		body.sync_to_physics = true          # 运动学体速度传递给站立刚体(任务3 验收)
		body.collision_layer = 1             # 行驶面
		body.collision_mask = 2              # 球层(对称可见,保 Jolt 配对)
		if p.has("rings"):
			# 13.0 圆缘叶片:挂 SDF 解析法线体(球的圆滑体通道;数据按 model_scale 缩放)
			body.set_script(load("res://scripts/blade_body.gd"))
			var rr: Array = []
			for ring in (p["rings"] as Array):
				var pv := PackedVector2Array()
				for pt in (ring as Array):
					pv.append(Vector2(float(pt[0]), float(pt[1])) * model_scale)
				rr.append(pv)
			body.set("rings", rr)
			body.set("rim_r", float(p["rim_r"]) * model_scale)
			body.set("core_half", float(p["core_half"]) * model_scale)
		var verts: Array = p["verts"]
		var faces: Array = p["faces"]
		body.add_child(_make_mesh(verts, faces, col, p.get("vnormals")))
		body.add_child(_make_collision(verts, faces, _v3(p["bbox_size"])))
		add_child(body)
		part_bodies.append(body)


func _make_mesh(verts: Array, faces: Array, col: Color, vnormals = null) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for face in faces:
		var a := _gv(verts[face[0]])
		var b := _gv(verts[face[1]])
		var c := _gv(verts[face[2]])
		if vnormals != null:
			# 13.0 圆缘:逐顶点解析法线(平滑着色;缩放不改方向)
			st.set_normal(_v3((vnormals as Array)[face[0]]))
			st.add_vertex(a)
			st.set_normal(_v3((vnormals as Array)[face[2]]))
			st.add_vertex(c)
			st.set_normal(_v3((vnormals as Array)[face[1]]))
			st.add_vertex(b)
			continue
		var n := (b - a).cross(c - a).normalized()  # 源 CCW 绕序的外向法线
		st.set_normal(n)
		st.add_vertex(a)   # 反转为 (a,c,b):Godot 前面=顺时针
		st.set_normal(n)
		st.add_vertex(c)
		st.set_normal(n)
		st.add_vertex(b)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = st.commit()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = MAT_ROUGHNESS
	mat.metallic = MAT_METALLIC
	mi.material_override = mat
	return mi


func _make_collision(verts: Array, faces: Array, bbox_size: Vector3) -> CollisionShape3D:
	var cs := CollisionShape3D.new()
	cs.name = "Collision"
	if collision_as_box:
		# 兜底:7m 厚扁盒(局部厚度沿 Z),叶形仅视觉
		var box := BoxShape3D.new()
		box.size = bbox_size * model_scale
		cs.shape = box
		cs.position = _bbox_center(verts)
	else:
		var tri := PackedVector3Array()
		tri.resize(faces.size() * 3)
		var o := 0
		for face in faces:
			tri[o] = _gv(verts[face[0]])
			tri[o + 1] = _gv(verts[face[2]])   # 与渲染同序反转
			tri[o + 2] = _gv(verts[face[1]])
			o += 3
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(tri)
		cs.shape = shape
	return cs


func _bbox_center(verts: Array) -> Vector3:
	var lo := _gv(verts[0])
	var hi := lo
	for v in verts:
		var p := _gv(v)
		lo = lo.min(p)
		hi = hi.max(p)
	return (lo + hi) * 0.5


func _v3(a) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _gv(a) -> Vector3:   # 几何量读取:JSON 基准值 × model_scale
	return _v3(a) * model_scale
