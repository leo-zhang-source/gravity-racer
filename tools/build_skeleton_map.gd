extends SceneTree
## 改进计划11.0 任务2:生成机械平衡骨架初始地图 scenes/skeleton_map.tscn。
## 用法: <Godot可执行文件> --headless --path . -s tools/build_skeleton_map.gd
## ⚠️ 会整体覆盖 skeleton_map.tscn。骨架 11 件本体由 skeleton_wave.gd 运行时从 JSON 建
## (避免把 7k 三角面序列化进 .tscn,也避开".tscn 派生属性压住脚本重建"陷阱——修复计划8.0③)。
##
## 场景实例上的行波参数 = 地图可玩起步值(任务4):amp 8° / f 0.038Hz(原×0.10) / bob 14m
##   → 叶尖峰速实测 9.79 m/s ≤ 10(tools/skeleton_fk_golden.py 实测;原观感值是脚本默认)。
## 环境沿用源配色:背景/雾 #10141c、地面 #1a202c(y=−245m,r=910m,源 GROUND_Y=−175mm×1.4)。

const OUT := "res://scenes/skeleton_map.tscn"
# xizhe 反馈(2026-07-11):①卷曲减少一点 ②在 1:1400 基准上再放大 10 倍 ③球每次刷新贴模型。
# 出生点不再烘进场景——skeleton_wave.gd 启动时把球摆上 P1 叶面、每帧刷新 R 复位点(反馈③)。
const MODEL_SCALE := 10.0   # ×JSON 基准(最大叶片 1.68×2.07km,链长 ~1.9km)
const CURL_SCALE := 0.75    # 卷曲程度(1=原版全卷;"减少一点"起步值,Inspector 可调)

func _initialize() -> void:
	var root := Node3D.new()
	root.name = "SkeletonMap"

	_add_environment(root)
	_add_ground(root)
	_add_skeleton(root)
	_add_ball(root)
	_add_camera(root)
	_add_hud(root)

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

func _add_skeleton(root: Node3D) -> void:
	var sk := Node3D.new()
	sk.name = "Skeleton"
	sk.set_script(load("res://scripts/skeleton_wave.gd"))
	# 地图可玩起步值(任务4;脚本默认=原观感 8°/0.38Hz/14m,两组见 README 参数日志)
	sk.set("wave_enabled", true)
	sk.set("amp_deg", 8.0)
	sk.set("freq_hz", 0.038)
	sk.set("bob_m", 14.0 * MODEL_SCALE)   # bob 是几何位移,随模型缩放
	sk.set("curl_scale", CURL_SCALE)
	sk.set("model_scale", MODEL_SCALE)
	sk.set("ball_path", NodePath("../Ball"))
	root.add_child(sk)

func _add_ground(root: Node3D) -> void:
	var g := StaticBody3D.new()
	g.name = "Ground"
	g.collision_layer = 1
	# 顶面 y=−245×MODEL_SCALE(源 GROUND_Y=−175mm ×1.4 ×模型缩放)
	g.position = Vector3(0, -245.0 * MODEL_SCALE - 10.0, 0)
	var cs := CollisionShape3D.new()
	cs.name = "Collision"
	var cyl := CylinderShape3D.new()
	cyl.radius = 910.0 * MODEL_SCALE
	cyl.height = 20.0
	cs.shape = cyl
	g.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var m := CylinderMesh.new()
	m.top_radius = 910.0 * MODEL_SCALE
	m.bottom_radius = 910.0 * MODEL_SCALE
	m.height = 20.0
	m.radial_segments = 64
	mi.mesh = m
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#1a202c")
	mat.roughness = 0.95
	mi.material_override = mat
	g.add_child(mi)
	root.add_child(g)

func _add_ball(root: Node3D) -> void:
	var ball := RigidBody3D.new()
	ball.name = "Ball"
	ball.set_script(load("res://scripts/ball.gd"))
	ball.position = Vector3.ZERO   # 占位:skeleton_wave._place_ball 启动时摆上 P1 叶面
	ball.set("heading", Vector3(0, 0, 1))   # P1 顶面切向(法线≈(0.73,0.68,0),z 向恒切)
	ball.mass = 1.0
	ball.gravity_scale = 0.0
	ball.collision_layer = 2
	ball.collision_mask = 1
	ball.contact_monitor = true
	ball.max_contacts_reported = 8
	ball.can_sleep = false
	ball.continuous_cd = true
	var pm := PhysicsMaterial.new()
	pm.friction = 0.125   # μ补偿:= 0.25×g/(g+A)=0.25×25/50=0.125(13.0 A=25;修复计划8.0①)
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

func _add_camera(root: Node3D) -> void:
	var rig := Node3D.new()
	rig.name = "CameraRig"
	rig.set_script(load("res://scripts/camera_rig.gd"))
	rig.set("ball_path", NodePath("../Ball"))
	rig.position = Vector3.ZERO    # camera_rig._ready 自吸附到球
	var cam := Camera3D.new()
	cam.name = "Camera3D"
	cam.current = true
	cam.far = 3000.0 * MODEL_SCALE   # 骨架跨度/地面盘/雾远端 随模型缩放
	rig.add_child(cam)
	root.add_child(rig)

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
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#10141c")           # 源 scene.background
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	# 源 HemisphereLight(天 #bcd4ff / 地 #30281e, 0.75) 的均值近似
	env.ambient_light_color = Color(0.46, 0.49, 0.56)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR  # 贴近源 three.js 传统 gamma 输出
	# 源为线性雾 700→1600mm(×1.4=980→2240m,再×模型缩放);指数雾密度 ∝ 1/尺度
	env.fog_enabled = true
	env.fog_light_color = Color("#10141c")
	env.fog_density = 0.0012 / MODEL_SCALE
	we.environment = env
	root.add_child(we)

	var light := DirectionalLight3D.new()
	light.name = "Sun"
	light.light_color = Color("#fff2df")
	light.light_energy = 1.0
	light.shadow_enabled = true
	# 对照视角距叶片 ~640m×缩放,地面投影是源观感的显著要素;短了会把阴影裁掉
	light.directional_shadow_max_distance = 2000.0 * MODEL_SCALE
	# 源 sun.position=(180,320,160) 照向原点
	var t := Transform3D.IDENTITY
	t = t.looking_at(-Vector3(180, 320, 160).normalized(), Vector3.UP)
	light.transform = t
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
