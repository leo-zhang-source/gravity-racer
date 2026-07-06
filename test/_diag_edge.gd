extends SceneTree
## T1 诊断:慢速滚过凸棱/侧缘时的原始接触数据。
## 目的:验证设计师假设"慢速滚过棱时侧面无碰撞冲量",据此选面检测重构方案。
## 用速度伺服匀速进给到棱边(否则低速惯性被摩擦瞬间磨掉),过棱后放手看物理。
## 用法: <Godot> --headless --path . -s test/_diag_edge.gd

var ball

func _initialize() -> void:
	var scene: Node = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	ball.autopilot = true
	_run()

func _run() -> void:
	for i in 30:
		await physics_frame
	# 台阶北凸棱 z=14(无弧);顶面 y=2,起点距棱 0.7m
	for spd in [0.3, 0.6, 1.0]:
		await _roll("台阶北棱 z=14", Vector3(19, 2.5, 13.3), Vector3(0, 0, 1), spd)
	# 主地面南侧缘 z=-16(开放边缘);顶面 y=0,起点距缘 0.7m
	for spd in [0.3, 0.6, 1.0]:
		await _roll("南侧缘 z=-16", Vector3(-10, 0.5, -15.3), Vector3(0, 0, -1), spd)
	# 慢速撞墙(反向验证:凹角/撞墙无论多慢都要上墙,不能误判成凸棱飞出)
	# 墙B 西立面 x=22(FloorEast 之上),起点距墙 0.7m,朝 +x 慢速撞
	for spd in [0.3, 0.6, 1.0]:
		await _roll("慢速撞墙B x=22", Vector3(21.3, 0.5, -9), Vector3(1, 0, 0), spd)
	quit(0)

func _roll(tag: String, pos: Vector3, head: Vector3, spd: float) -> void:
	ball.auto_throttle = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = head
	ball.airborne_time = 0.0
	ball.clear_surface_state()   # 瞬移后清面检测状态,防上个场景基准残留
	for i in 20:
		await physics_frame
	ball.trace.clear()
	ball.diag_contacts = true
	var outcome := "超时"
	var t0 := Engine.get_physics_frames()
	while float(Engine.get_physics_frames() - t0) / 60.0 < 6.0:
		await physics_frame
		# 速度伺服:仍在原顶面(重力向下)时维持水平匀速进给,垂直分量自由
		if ball.grounded and ball.gravity_dir.dot(Vector3.DOWN) > 0.9:
			ball.linear_velocity = head * spd + Vector3(0, ball.linear_velocity.y, 0)
		if not ball.grounded and ball.airborne_time > 0.3:
			outcome = "离面坠落(重力仍=%s)" % str(ball.gravity_dir.snappedf(0.01))
			break
		# 重力被水平面法线接管(上墙):撞墙场景期望,棱/缘场景=卷棱bug
		var g: Vector3 = ball.gravity_dir
		if absf(g.y) < 0.5:
			outcome = "上墙/换面(重力变%s)" % str(g.snappedf(0.01))
			break
	ball.diag_contacts = false
	print("\n==== %s  伺服%.1fm/s → %s ====" % [tag, spd, outcome])
	var lines: Array = ball.trace
	for line in lines.slice(maxi(0, lines.size() - 16)):   # 只看过棱那 16 帧
		print("  ", line)
