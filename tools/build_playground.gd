extends SceneTree
## 一次性工具:生成手感验证游乐场 scenes/playground.tscn(《Demo计划》§1 的全部几何)
## 用法: <Godot可执行文件> --headless --path . -s tools/build_playground.gd
## ⚠️ 会整体覆盖 playground.tscn——若已在编辑器里手改过几何,先备份再跑。
## 生成后几何归设计侧:直接在 Godot 编辑器里改 CSG 节点即可,不必再跑本脚本。

const OUT := "res://scenes/playground.tscn"

func _initialize() -> void:
	var root := Node3D.new()
	root.name = "Playground"

	_add_environment(root)
	_add_geometry(root)
	_add_ball(root)
	_add_camera(root)
	_add_wrap(root)
	_add_hud(root)
	_add_debug_viz(root)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	if packed.pack(root) != OK:
		push_error("PackedScene.pack 失败")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute("res://scenes")
	var err := ResourceSaver.save(packed, OUT)
	print("生成 %s -> %s" % [OUT, error_string(err)])
	quit(0 if err == OK else 1)

# ―――― 场地几何 ――――
# 布局(俯视,y=0 为主地面顶面):
#   FloorWest x[-24,4] / FloorEast x[14,24],中间 x(4,14) 是 10m 宽贯通沟壑(循环电梯)
#   WallA:北边 x[-24,-4] 高 10m,底部 R1.5 过渡弧(急弯上墙)
#   WallB:东边 z[-16,-2] 高 10m,底部 R3.0 过渡弧(缓弯上墙,对比手感)
#   StepDeck:东地面上 2m 高小台,南面 R0.75 小弧上台,驶下即"台阶跌落"
#   四周其余边缘全开放(掉落回环入口)
func _add_geometry(root: Node3D) -> void:
	var geo := Node3D.new()
	geo.name = "Geometry"
	root.add_child(geo)

	# 地板压暗(0.72→~0.5):亮背景/雾(0.68)下,近处地面要暗才有对比、清晰;远处被亮雾
	# 推回背景色而融入——近暗远亮的纵深(修复计划4.0 T4,codex 指出原来偏白偏平)
	# 13.0 任务4:凹角过渡弧 1.5/3.0 → 15/30 两档("角度平缓"适用凹角:80m/s 全速过弯
	# 向心 v²/r 从 ~4300 压到 ≤430 m/s²)。连带:墙体加高(弧要贴墙 15/30m)、东场加宽
	# (R30 弧沿 x 吃 30m 地面);终速 90 → 统一单元 U 94.5→112.5m,场地放大后仍在单元内。
	_box(geo, "FloorWest", Vector3(28, 2, 34), Vector3(-10, -1, 1), Color(0.50, 0.52, 0.55))
	_box(geo, "FloorEast", Vector3(36, 2, 34), Vector3(32, -1, 1), Color(0.47, 0.49, 0.52))
	_box(geo, "WallA", Vector3(20, 22, 2), Vector3(-14, 11, 17), Color(0.55, 0.62, 0.78))
	_box(geo, "WallB", Vector3(2, 38, 14), Vector3(49, 19, -9), Color(0.52, 0.72, 0.70))
	_box(geo, "StepDeck", Vector3(8, 2, 8), Vector3(19, 1, 10), Color(0.60, 0.74, 0.55))

	# 改进计划9.0 任务4:全圆角横梁(变更4前哨)——横跨沟壑 x∈[4,14],顶面与地板齐平,
	# 下方即沟壑虚空:可绕梁 360° 卷行(顶→侧→底悬挂),低速吸着卷、高速离心挣脱。
	var beam := CSGPolygon3D.new()
	beam.name = "RoundedBeam"
	beam.set_script(load("res://scripts/rounded_beam.gd"))
	beam.set("beam_width", 3.0)
	beam.set("beam_height", 2.0)
	beam.set("corner_radius", 1.0)
	beam.set("arc_segments", 24)
	beam.depth = 10.0
	beam.smooth_faces = true
	beam.use_collision = true
	beam.collision_layer = 1
	beam.material = _mat(Color(0.66, 0.55, 0.78))
	# 基:local x→世界+Z、y→+Y、z→−X ⇒ MODE_DEPTH(−Z)挤出=世界+X,origin 为跨度西端
	beam.transform = Transform3D(
		Basis(Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(-1, 0, 0)), Vector3(4, -1, -10))
	geo.add_child(beam)

	var orange := Color(0.85, 0.60, 0.35)
	# 过渡弧本地约定:+X=离墙方向,+Y=上;⚠️ CSGPolygon3D MODE_DEPTH 沿本地 −Z 挤出
	# (Godot 4.6 实测,烘焙顶点 z∈[−depth,0]),origin 参数给"跨度起点",_fillet 内
	# 会沿 +Z 轴平移 depth 补偿。预期跨度:A x∈[-24,-4]、B z∈[-16,-2]、Step x∈[15,23]
	_fillet(geo, "FilletA", 15.0, 20.0, Vector3(0, 0, -1), Vector3(-24, 0, 16), orange)
	_fillet(geo, "FilletB", 30.0, 14.0, Vector3(-1, 0, 0), Vector3(48, 0, -2), orange)
	_fillet(geo, "FilletStep", 0.75, 8.0, Vector3(0, 0, -1), Vector3(15, 0, 6), orange)

func _box(parent: Node3D, name: String, size: Vector3, pos: Vector3, color: Color) -> void:
	var b := CSGBox3D.new()
	b.name = name
	b.size = size
	b.position = pos
	b.use_collision = true
	b.collision_layer = 1
	b.material = _mat(color)
	parent.add_child(b)

func _fillet(parent: Node3D, name: String, radius: float, depth: float,
		x_axis: Vector3, origin: Vector3, color: Color) -> void:
	var f := CSGPolygon3D.new()
	f.name = name
	f.set_script(load("res://scripts/fillet_arc.gd"))
	f.set("radius", radius)
	f.set("segments", 96)   # 8.0:24→96,消 R3 弧弦节点微脱离(见 fillet_arc.gd 注释)
	f.depth = depth
	f.use_collision = true
	f.collision_layer = 1
	f.material = _mat(color)
	var y := Vector3.UP
	var z_axis := x_axis.cross(y)
	# MODE_DEPTH 沿本地 −Z 挤出:origin 是跨度起点,节点原点要放到跨度终点(+Z 方向)
	f.transform = Transform3D(Basis(x_axis, y, z_axis), origin + z_axis * depth)
	parent.add_child(f)

# ―――― 球 ――――
func _add_ball(root: Node3D) -> void:
	var ball := RigidBody3D.new()
	ball.name = "Ball"
	ball.set_script(load("res://scripts/ball.gd"))
	ball.position = Vector3(-14, 1, -8)      # 出生:西地面,面朝墙A(22m 助跑)
	ball.set("heading", Vector3(0, 0, 1))
	ball.mass = 1.0
	ball.gravity_scale = 0.0                 # 世界重力归零,重力完全由脚本施加
	ball.collision_layer = 2
	ball.collision_mask = 1
	ball.contact_monitor = true              # 接触法线 = 重力来源,必须开
	ball.max_contacts_reported = 8
	ball.can_sleep = false                   # 睡眠会停掉 _integrate_forces,禁
	ball.continuous_cd = true
	var pm := PhysicsMaterial.new()
	# 低摩擦:驱动/刹车/抓地全是显式力,摩擦只管滚动视觉(高了会在过弧大法向力下狠拖切向速度)。
	# 修复计划8.0 μ补偿:A段吸附使正压 g→g+a_mag,若 μ 不动,μN 跨过滑/滚阈值、平地加速被改
	# ≈10%(验收实测)。保持摩擦力不变:μ = 0.25×g/(g+mag_contact_accel) = 0.25×25/37.5 ≈ 0.167。
	# ⚠️ 若改 mag_contact_accel,此值须按公式同步重算。(A 试过 20:放大入弧弹开且无体感收益,回 12.5。)
	pm.friction = 0.125
	pm.bounce = 0.0
	ball.physics_material_override = pm

	var cs := CollisionShape3D.new()
	cs.name = "CollisionShape3D"
	var sph := SphereShape3D.new()
	sph.radius = 0.5
	cs.shape = sph
	ball.add_child(cs)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	mi.mesh = sm
	mi.material_override = _mat(Color(0.82, 0.25, 0.22))
	ball.add_child(mi)

	# 三个白点嵌在球面上:让滚动肉眼可见
	var dot_mesh := SphereMesh.new()
	dot_mesh.radius = 0.12
	dot_mesh.height = 0.24
	var dot_mat := _mat(Color(0.95, 0.95, 0.92))
	var dot_pos := [Vector3(0.44, 0, 0), Vector3(0, 0.44, 0), Vector3(0, 0, 0.44)]
	for i in 3:
		var d := MeshInstance3D.new()
		d.name = "Dot%d" % i
		d.mesh = dot_mesh
		d.material_override = dot_mat
		d.position = dot_pos[i]
		ball.add_child(d)

	root.add_child(ball)

# ―――― 相机 / 回环 / HUD / 环境 ――――
func _add_camera(root: Node3D) -> void:
	var rig := Node3D.new()
	rig.name = "CameraRig"
	rig.set_script(load("res://scripts/camera_rig.gd"))
	rig.set("ball_path", NodePath("../Ball"))
	rig.position = Vector3(-14, 1, -8)
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.current = true
	cam.far = 500.0   # T5:垂直单元~100m,要看得到 ±2 层竖直副本(±200m)+余量
	rig.add_child(cam)
	root.add_child(rig)

func _add_wrap(root: Node3D) -> void:
	var wrap := Node3D.new()
	wrap.name = "WorldWrap"
	wrap.set_script(load("res://scripts/world_wrap.gd"))
	wrap.set("geometry_path", NodePath("../Geometry"))
	wrap.set("ball_path", NodePath("../Ball"))
	root.add_child(wrap)

func _add_debug_viz(root: Node3D) -> void:
	var viz := MeshInstance3D.new()
	viz.name = "DebugViz"
	viz.set_script(load("res://scripts/debug_viz.gd"))
	viz.set("ball_path", NodePath("../Ball"))
	root.add_child(viz)

func _add_hud(root: Node3D) -> void:
	var hud := CanvasLayer.new()
	hud.name = "HUD"
	hud.set_script(load("res://scripts/hud.gd"))
	hud.set("ball_path", NodePath("../Ball"))
	var label := Label.new()
	label.name = "Label"
	label.position = Vector2(14, 10)
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_color", Color(1, 1, 1))
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.65))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	hud.add_child(label)
	root.add_child(hud)

func _add_environment(root: Node3D) -> void:
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	var env := Environment.new()
	# 问题清单 #4:灰盒阶段天空必须完全均匀(纯色)——有渐变的天空自带方向感,
	# 重力一转或瞬移一发生就暴露跳变。任意重力方向下天空看起来完全一样。
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.68, 0.70, 0.73)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.79, 0.81)
	env.ambient_light_energy = 1.2   # 提亮:墙面/底面(背光面)可读性
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	# 修复计划4.0 T3:雾-层配比消除"地图闪现"。垂直单元~104m,近层104/远层208m。
	# 指数雾 0.006:208m 达 71%、104m 达 46%——配合副本按层材质淡出(world_wrap far_fade,
	# 远层材质≈背景),远层的"出现"被双重手段(材质≈背景 + 雾)盖住,坠落无 pop-in。
	env.fog_enabled = true
	env.fog_light_color = Color(0.68, 0.70, 0.73)
	env.fog_density = 0.006
	env.fog_aerial_perspective = 0.5   # 减轻近处雾感,保近层可辨
	we.environment = env
	root.add_child(we)

	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.rotation_degrees = Vector3(-48, -32, 0)
	light.shadow_enabled = true
	root.add_child(light)

func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.9
	return m

func _set_owner_recursive(node: Node, root: Node) -> void:
	for child in node.get_children():
		child.owner = root
		_set_owner_recursive(child, root)
