extends SceneTree
## 改进计划11.0 · 有头录帧:骨架地图 vs HTML 并排对照素材(任务2/5 保色保动作)。
## 相机严格对齐源 resetCurl 视角:target=(−45,−15,0)mm、r=460、th=1.30、ph=1.35、fov45,
## 全部 ×1.4 换算。产出:OUT_DIR/static.png(curl 静止位形)+ wave_XX.png(原观感行波一个周期)。
## 用法: <Godot> --path . -s test/_livecheck_skeleton.gd

const OUT_DIR := "/tmp/lc_skeleton"

var skel: Node3D
var frame_idx := 0

func _initialize() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	var scene: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	skel = scene.get_node("Skeleton")
	skel.set("wave_enabled", false)
	# 金标准态(1:1400、卷曲 1.0):与 HTML 源逐像素对照的锚定形态;
	# 场景默认(×10、卷曲 0.75)另拍 map_default.png 供设计侧看新形态
	skel.set("model_scale", 1.0)
	skel.set("curl_scale", 1.0)
	skel.set("bob_m", 14.0)
	root.add_child(scene)
	scene.get_node("Ball").autopilot = true
	# 观察相机(压过 CameraRig 的 current)
	var cam := Camera3D.new()
	cam.name = "SpectatorCam"
	cam.fov = 45.0
	cam.far = 3000.0
	var eye := Vector3(75.07, 85.74, 432.49) * 1.4
	var target := Vector3(-45, -15, 0) * 1.4
	# ⚠️ 不能用 look_at:_initialize 阶段节点报"Not inside tree"静默失败(相机保持默认
	# 朝向,取景全偏),直接构造 Transform3D(Basis.looking_at 与树无关)
	cam.transform = Transform3D(Basis.looking_at(target - eye, Vector3.UP), eye)
	root.add_child(cam)
	cam.current = true
	_run()

func _run() -> void:
	await _steps(20)
	await _snap("static")
	# 原观感行波:一个周期 2.632s,每 0.2s(=12 物理帧)一帧 ×14。
	# ⚠️ 采帧锚定骨架自己的 _frame 计数,且截帧期间冻结驱动器——_snap 里等渲染的
	# 2 个 process_frame 会多跑 ~2 物理帧,不锚定的话帧距漂到 ~0.233s 且随渲染帧率
	# 不可复现(评审确认项)。
	skel.set("amp_deg", 8.0)
	skel.set("freq_hz", 0.38)
	skel.set("bob_m", 14.0)
	skel.set("wave_enabled", true)
	skel.set("_frame", 0)
	for i in 14:
		while int(skel.get("_frame")) < 12 * (i + 1):
			await physics_frame
		await _snap("wave_%02d" % i)
	# 场景默认形态展示(×10 / 卷曲 0.75 / 动态出生):同视角等比拉远
	skel.get_parent().queue_free()
	await _steps(3)
	var scene2: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	skel = scene2.get_node("Skeleton")
	root.add_child(scene2)
	scene2.get_node("Ball").autopilot = true
	var cam2 := Camera3D.new()
	cam2.fov = 45.0
	cam2.far = 40000.0
	var eye2 := Vector3(75.07, 85.74, 432.49) * 14.0
	var target2 := Vector3(-45, -15, 0) * 14.0
	cam2.transform = Transform3D(Basis.looking_at(target2 - eye2, Vector3.UP), eye2)
	root.add_child(cam2)
	cam2.current = true
	await _steps(30)
	await _snap("map_default")
	print("LC_SKEL: 输出 %d 帧 → %s" % [frame_idx, OUT_DIR])
	quit(0)

func _snap(tag: String) -> void:
	skel.set_physics_process(false)   # 冻结驱动器:等渲染的两帧里位姿不再前进
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png("%s/%s.png" % [OUT_DIR, tag])
	frame_idx += 1
	skel.set_physics_process(true)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame
