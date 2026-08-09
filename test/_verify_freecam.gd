extends SceneTree
## 改进计划12.0 无限制自由视角验收(串行门禁:任一阶段硬败即停):
##   T1 四元数轨道核心(过极点整转) → T2 翻滚回正弹簧 → T3 全向防穿模 → T4 WASD 极点
## 体感项(眩晕/终验)归 xizhe(任务5)。
## 用法: <Godot> --headless --path . -s test/_verify_freecam.gd   退出码 0=全过 1..4=对应阶段硬败
## ⚠️ Engine.time_scale=1(物理验证铁律);计时用 Engine.get_physics_frames()。

var ball
var cam_rig
var cam: Camera3D
var report: Array[String] = []
var fails := 0

# 每帧 6px × 0.22°/px = 1.32°/帧;整圈 360° ≈ 273 帧
const PX := 6.0
const DEG_PER_FRAME := 6.0 * 0.22
const CIRCLE_FRAMES := 273

var _scene: Node

func _initialize() -> void:
	Engine.time_scale = 1.0
	_scene = (load("res://scenes/playground.tscn") as PackedScene).instantiate()
	root.add_child(_scene)
	_bind()
	ball.autopilot = false   # 手动路径(相机注入移动基)
	_run()

func _bind() -> void:
	ball = _scene.get_node("Ball")
	cam_rig = _scene.get_node("CameraRig")
	cam = _scene.get_node("CameraRig/Camera3D")

## 切换场景(T3 动平台段用):释放当前场景、加载新场景并重绑节点
func _swap_scene(path: String) -> void:
	_scene.queue_free()
	await _steps(2)
	_scene = (load(path) as PackedScene).instantiate()
	root.add_child(_scene)
	_bind()
	await _steps(30)

func _run() -> void:
	await _steps(40)

	# ================= T1 · 四元数轨道核心(无钳制过极点) =================
	print("\n===== T1 四元数轨道核心 =====")
	# T1 隔离回正弹簧(任务2 特性单独在 T2 验):纯竖直拖动过极点后 roll=180°,弹簧若在
	# 拖动中解滚会把圆变成螺旋(物理正确的期望交互),但 T1 要验的是"核心基无奇点"。
	var rate0: float = cam_rig.roll_align_rate
	cam_rig.roll_align_rate = 0.0
	await _reset_flat()

	# a) 垂直整转 3 圈(过顶、过底各 3 次):逐帧姿态连续、无翻滚跳变、无卡滞、无 NaN
	var r := await _sweep(Vector2(0, PX), CIRCLE_FRAMES * 3)
	_measure("T1a 垂直3圈: 姿态步进[%.2f°,%.2f°]/帧 位移峰值%.2fm 过极点%d次 水平穿越%d次 正交性偏差%.4f"
		% [r["step_min"], r["step_max"], r["jump_max"], r["poles"], r["zeros"], r["det_err"]])
	_check("T1a 无单帧翻滚/跳变(姿态步进 ≤2.5°/帧)", r["step_max"] <= 2.5)
	_check("T1a 无卡滞(每帧都在转,步进 ≥0.6°/帧)", r["step_min"] >= 0.6)
	_check("T1a 确实过极点(顶/底合计 ≥6 次)", r["poles"] >= 6)
	_check("T1a 相机位置连续(单帧位移 <1.2m,含贴地滑行段)", r["jump_max"] < 1.2)
	_check("T1a 姿态基保持正交(det 偏差 <0.01,无 NaN)", r["det_err"] < 0.01 and not r["nan"])

	# b) 水平整转 3 圈:同标准;且视线俯仰角全程不变、每圈回到起始方向
	await _reset_flat()
	var v0: Vector3 = cam_rig.view_dir()
	var r2 := await _sweep(Vector2(PX, 0), CIRCLE_FRAMES * 3)
	var v3: Vector3 = cam_rig.view_dir()
	_measure("T1b 水平3圈: 姿态步进[%.2f°,%.2f°]/帧 位移峰值%.2fm 俯仰漂移%.3f 终点·起点=%.4f"
		% [r2["step_min"], r2["step_max"], r2["jump_max"], r2["vup_drift"], v3.dot(v0)])
	_check("T1b 无单帧跳变且无卡滞(0.6°≤步进≤2.5°)",
		r2["step_max"] <= 2.5 and r2["step_min"] >= 0.6)
	_check("T1b 俯仰角全程锁定(视线·up 漂移 <0.02)", r2["vup_drift"] < 0.02)
	_check("T1b 三圈后回到起始视向(dot >0.995)", v3.dot(v0) > 0.995)

	# c) 俯仰方向约定回归(48651c1:鼠标上滑=视角向上)
	await _reset_flat()
	var vu0: float = cam_rig.view_dir().dot(cam_rig._up)
	for i in 10:
		cam_rig._mouse_delta += Vector2(0, -PX)   # 鼠标上滑
		await physics_frame
	var vu1: float = cam_rig.view_dir().dot(cam_rig._up)
	_measure("T1c 鼠标上滑10帧: 视线·up %.3f → %.3f(期望增大=向上)" % [vu0, vu1])
	_check("T1c 鼠标上滑 → 视角向上(方向约定不回归)", vu1 > vu0 + 0.05)

	cam_rig.roll_align_rate = rate0
	if fails > 0:
		_finish(1, "T1 未过")
		return

	# ================= T2 · 翻滚回正弹簧 =================
	print("\n===== T2 翻滚回正弹簧 =====")
	# a) 真实场景:水平快甩过头顶到反侧水平(倒挂 roll≈180°),松手测收敛。
	# 180° 是最坏情形:45°/s(计划起调值)理论 ≈4s,按"收敛且平滑"断言,时长记录交 xizhe;
	# 设计验收字面"2s 内 roll≤2°"以 75° 中等甩幅在 T2b 断言(45°/s 对 ≤75° 满足 2s)。
	await _reset_flat()
	cam_rig.set_view_dir(Vector3(1, 0, 0))
	await _steps(2)
	for i in 137:
		cam_rig._mouse_delta += Vector2(0, -PX)   # 上甩 180.8°:过顶到反侧
		await physics_frame
	var roll_at_release := _roll()
	var conv := await _watch_roll(6.0)
	_measure("T2a 甩过顶松手: 松手roll=%.0f° 收敛(≤2°)用时 %s 峰值角速度 %.1f°/s 最大提速 %.1f°/s/帧"
		% [roll_at_release, ("%.2fs" % conv["t2"]) if conv["t2"] >= 0.0 else ">6s",
		conv["omega_max"], conv["omega_jump"]])
	_check("T2a 倒挂自动回正(180° 最坏情形 ≤5s,时长实测记录交 xizhe)",
		roll_at_release > 150.0 and conv["t2"] >= 0.0 and conv["t2"] <= 5.0)
	_check("T2a 回正角速度不超上限且无阶跃(≤rate+2°/s,单帧提速 ≤3°/s)",
		conv["omega_max"] <= cam_rig.roll_align_rate + 2.0 and conv["omega_jump"] <= 3.0)
	_check("T2a 单调回正无回弹(roll 无上行 >1°)", conv["rebound"] <= 1.0)

	# b) 中等甩幅(75° 注入滚转):设计验收字面——2s 内地平线回水平(roll ≤2°)
	await _reset_flat()
	cam_rig._orbit = cam_rig._orbit.rotated(cam_rig.view_dir(), deg_to_rad(75.0))
	var conv_b := await _watch_roll(3.0)
	_measure("T2b 注入75°滚转: 收敛(≤2°)用时 %s"
		% (("%.2fs" % conv_b["t2"]) if conv_b["t2"] >= 0.0 else ">3s"))
	_check("T2b 2s 内地平线回到水平(roll ≤2°,设计验收)",
		conv_b["t2"] >= 0.0 and conv_b["t2"] <= 2.0)

	# c) 极点死区:视线距顶 15°(<25° 死区),注入 30° 滚转 → 回正不介入;死区内环绕同样不介入
	await _reset_flat()
	cam_rig.set_view_dir((Vector3.UP + Vector3(1, 0, 0) * tan(deg_to_rad(15.0))).normalized())
	await _steps(2)
	cam_rig._orbit = cam_rig._orbit.rotated(cam_rig.view_dir(), deg_to_rad(30.0))
	var r_dz0 := _roll()
	await _steps(120)   # 静置 2s
	var r_dz1 := _roll()
	for i in 60:        # 死区内环绕 1s(yaw)
		cam_rig._mouse_delta += Vector2(PX, 0)
		await physics_frame
	var r_dz2 := _roll()
	_measure("T2c 死区(距顶15°): 注入30° → 静置2s后 %.1f° → 环绕1s后 %.1f°" % [r_dz1, r_dz2])
	_check("T2c 死区内回正不介入(静置漂移 <0.5°)", absf(r_dz1 - r_dz0) < 0.5)
	_check("T2c 死区内环绕不抢镜头(roll 保持 ±2°)", absf(r_dz2 - r_dz0) < 2.0)

	# d) 静止 30s 无漂移(回正收敛后不振荡)
	await _reset_flat()
	var q0: Quaternion = cam.global_transform.basis.get_rotation_quaternion()
	var drift_max := 0.0
	for i in 1800:
		await physics_frame
		drift_max = maxf(drift_max,
			rad_to_deg(q0.angle_to(cam.global_transform.basis.get_rotation_quaternion())))
	_measure("T2d 静止30s: 姿态最大漂移 %.4f°" % drift_max)
	_check("T2d 静止 30s 画面无漂移/振荡(<0.1°)", drift_max < 0.1)

	if fails > 0:
		_finish(2, "T2 未过")
		return

	# ================= T3 · 全向防穿模收口 =================
	print("\n===== T3 全向防穿模 =====")
	# a) 乱拖压力(playground 三段 ×25s:贴墙停车 / 西地绕圈 / 墙B旁绕圈,种子伪随机拖拽):
	# 球形间隙violation 必须恒 0(硬穿模);球→相机隔断按 headless_sim 口径 <1%(薄边缘瞬态)
	cam_rig.log_clearance = true
	ball.autopilot = true
	# ⚠️ 坐标随 13.0 几何(FilletA=R15 起于 z=1、FilletB=R30 起于 x=−9.5)更新:
	# 旧"贴墙停车 z=13.8 / 墙B旁 x=16"已在巨弧体内部——CSG 空心腔内球形探针 0 命中、
	# 视线射线穿背面剔除面,防穿模断言在腔内是盲区(12.0 老坐标一个假红一个假绿)。
	var segs := [
		["贴弧墙停车(A弧脚)", Vector3(-14, 1, 0), Vector3(0, 0, -1), 0.0, 0.0],
		["西地绕圈", Vector3(-12, 1, -2), Vector3(1, 0, 0), 0.6, 1.0],
		["R30弧面绕圈(B弧脚)", Vector3(-4, 1.2, -2), Vector3(1, 0, 0), 0.5, 0.9],
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 12012
	for seg in segs:
		await _place(seg[1], seg[2])
		ball.auto_throttle = seg[3]
		ball.auto_steer = seg[4]
		cam_rig.clear_checks = 0
		cam_rig.clear_violations = 0
		cam_rig.ray_blocked = 0
		await _drag_random(rng, 25.0 * 60.0)
		ball.auto_throttle = 0.0
		ball.auto_steer = 0.0
		_measure("T3a %s 乱拖25s: 检查%d帧 硬穿模=%d 视线隔断=%d"
			% [seg[0], cam_rig.clear_checks, cam_rig.clear_violations, cam_rig.ray_blocked])
		_check("T3a %s:球形间隙恒 ≥margin−0.02(硬穿模=0)" % seg[0], cam_rig.clear_violations == 0)
		_check("T3a %s:视线隔断 <1%%(薄边缘瞬态口径)" % seg[0],
			cam_rig.ray_blocked < cam_rig.clear_checks / 100)

	# b) 近景渐隐:视线压到 −75°(贴地滑行臂长 ≈1.04m,进渐隐窗)→ 球透明;拉远 1s 内恢复
	ball.autopilot = false
	await _place(Vector3(-10, 1, 0), Vector3(1, 0, 0))
	cam_rig.set_view_dir(Vector3(1, -0.32, 0).normalized())
	await _steps(5)
	for i in 43:   # 18° → −75°
		cam_rig._mouse_delta += Vector2(0, -PX)
		await physics_frame
	await _steps(60)   # 渐隐阻尼收敛 1s
	var mesh: MeshInstance3D = ball.get_node("Mesh")
	var tr_near: float = mesh.transparency
	var arm_near: float = cam.global_position.distance_to(ball.global_position + cam_rig._up * cam_rig.aim_up)
	for i in 43:   # 拉回 18°
		cam_rig._mouse_delta += Vector2(0, PX)
		await physics_frame
	await _steps(60)   # 拉远后 1s
	var tr_far: float = mesh.transparency
	_measure("T3b 近景渐隐: 压近(臂长%.2fm)透明度=%.2f → 拉远1s后=%.3f" % [arm_near, tr_near, tr_far])
	_check("T3b 压到近景球体渐隐(透明度 ≥0.6,不糊死视线)", tr_near >= 0.6)
	_check("T3b 拉远 1s 内恢复不透明(透明度 ≤0.05)", tr_far <= 0.05)

	# c) 趴地仰视:视线缓扫到 −80°,相机沿地面滑行——臂长曲线连续、始终高于行驶面
	await _place(Vector3(-10, 1, 0), Vector3(1, 0, 0))
	cam_rig.set_view_dir(Vector3(1, -0.32, 0).normalized())
	await _steps(5)
	var jump_c := 0.0
	var min_h := 1e9
	var prev_c: Vector3 = cam.global_position
	for i in 148:   # 18°→−80°(74帧)→回 18°(74帧)
		cam_rig._mouse_delta += Vector2(0, -PX if i < 74 else PX)
		await physics_frame
		jump_c = maxf(jump_c, cam.global_position.distance_to(prev_c))
		prev_c = cam.global_position
		var up: Vector3 = -ball.gravity_dir
		min_h = minf(min_h, (cam.global_position - (ball.global_position - up * ball._radius)).dot(up))
	_measure("T3c 趴地仰视往返: 单帧最大位移 %.3fm 相机距行驶面最低 %.2fm" % [jump_c, min_h])
	_check("T3c 相机沿地面滑行无跳变(单帧位移 <1.0m,臂长曲线连续)", jump_c < 1.0)
	_check("T3c 无穿地(相机离行驶面 ≥扫掠余量)", min_h >= cam_rig.collide_margin - 0.02)

	# d) 动平台不豁免(11.0 骨架图):骑 P1 叶片 30s 乱拖,同 T3a 断言
	await _swap_scene("res://scenes/skeleton_map.tscn")
	await _steps(60)   # 出生贴叶落稳
	cam_rig.log_clearance = true
	cam_rig.clear_checks = 0
	cam_rig.clear_violations = 0
	cam_rig.ray_blocked = 0
	await _drag_random(rng, 30.0 * 60.0)
	_measure("T3d 骨架动平台乱拖30s: 检查%d帧 硬穿模=%d 视线隔断=%d 球贴面=%s"
		% [cam_rig.clear_checks, cam_rig.clear_violations, cam_rig.ray_blocked, ball.grounded])
	_check("T3d 动平台:硬穿模=0(动叶片不豁免)", cam_rig.clear_violations == 0)
	_check("T3d 动平台:视线隔断 <1%", cam_rig.ray_blocked < cam_rig.clear_checks / 100)

	# 回到 playground(T4 用)
	await _swap_scene("res://scenes/playground.tscn")
	ball.autopilot = false

	if fails > 0:
		_finish(3, "T3 未过")
		return

	# ================= T4 · WASD 移动基极点处理 =================
	print("\n===== T4 WASD 极点处理 =====")
	# a) 看正下方按住 W 10s:球沿屏幕上方向稳定直线滚动(方向波动 ≤3°)。
	# 路线=西南角纯平地对角线(13.0 后唯一平地块:x<−9.5(B弧脚)且 z<1(A弧起点),
	# 约 21m 对角净空;限速 1.5×10s≈15m 装得下。⚠️ 两代路线坑:12.0 首版 z 向直线末帧
	# 撞墙A旧弧;13.0 R30 大弧又吞掉对角线末段(爬坡重力连转,航向被弯出 88° 假波动)。
	var ra := await _pole_drive(Vector3(-22, 1, -14), Vector3(1, 0, 1), -90.0, 10.0)
	_measure("T4a 看正下按W 10s: 方向波动 %.2f°(基准=1.5s 时向),位移 %.1fm" % [ra["wobble"], ra["dist"]])
	_check("T4a 看正下:稳定直线(波动 ≤3°)", ra["wobble"] <= 3.0 and ra["dist"] > 10.0)

	# b) 看正上方同测(仰视极点:滞回硬选侧;屏幕上=−水平视向,反向对角线)
	var rb := await _pole_drive(Vector3(-11, 1, -3), Vector3(1, 0, 1), 90.0, 10.0)
	_measure("T4b 看正上按W 10s: 方向波动 %.2f°,位移 %.1fm" % [rb["wobble"], rb["dist"]])
	_check("T4b 看正上:稳定直线(波动 ≤3°)", rb["wobble"] <= 3.0 and rb["dist"] > 10.0)

	# c) 边环绕边按住 W 转一整圈:轨迹平滑连续无折角
	await _place(Vector3(-12, 1, -2), Vector3(1, 0, 0))
	cam_rig.set_view_dir(Vector3(1, -0.32, 0).normalized())
	await _steps(5)
	var accel_c: float = ball.accel
	ball.accel = 12.0   # 补步免疫(见 _pole_drive 注);12 对 4 m/s 圈的向心余量 3 rad/s 充足
	Input.action_press("move_forward")
	var step_max_c := 0.0
	var reversals := 0
	var turned := 0.0
	var prev_d := Vector3.ZERO
	for i in CIRCLE_FRAMES:
		cam_rig._mouse_delta += Vector2(PX, 0)
		await physics_frame
		var upb: Vector3 = -ball.gravity_dir
		var vt: Vector3 = ball.linear_velocity - upb * ball.linear_velocity.dot(upb)
		if vt.length() > 4.0:   # 限速 4:圈半径 ~2.9m,远离弧脚
			ball.linear_velocity = vt.normalized() * 4.0 \
				+ upb * ball.linear_velocity.dot(upb)
			vt = vt.normalized() * 4.0
		if vt.length() > 1.5:
			var dnow := vt.normalized()
			if prev_d != Vector3.ZERO:
				var st := rad_to_deg(dnow.angle_to(prev_d))
				step_max_c = maxf(step_max_c, st)
				if st > 90.0:
					reversals += 1
				turned += st
			prev_d = dnow
	Input.action_release("move_forward")
	ball.accel = accel_c
	_measure("T4c 环绕按W一圈: 方向单帧最大 %.1f° 反转 %d 次 累计转角 %.0f°"
		% [step_max_c, reversals, turned])
	_check("T4c 轨迹平滑无折角(单帧 ≤6°,零反转)", step_max_c <= 6.0 and reversals == 0)
	_check("T4c 确实绕了一整圈(累计转角 ≥300°)", turned >= 300.0)

	# d) 四方向"所想即所动" 20 次(3.0 T4 标准重跑,视向每轮打散)
	var acts := ["move_forward", "move_right", "move_back", "move_left"]
	var ok_n := 0
	for i in 20:
		await _place(Vector3(-12, 1, -2), Vector3(1, 0, 0))
		var yaw_deg := 137.0 * float(i)
		var vd := Vector3(1, -0.32, 0).normalized().rotated(Vector3.UP, deg_to_rad(yaw_deg))
		cam_rig.set_view_dir(vd)
		await _steps(3)
		var upd: Vector3 = -ball.gravity_dir
		var fwd_e: Vector3 = (vd - upd * vd.dot(upd)).normalized()
		var right_e: Vector3 = fwd_e.cross(upd)
		var expect: Vector3 = [fwd_e, right_e, -fwd_e, -right_e][i % 4]
		Input.action_press(acts[i % 4])
		await _steps(21)   # 0.35s
		Input.action_release(acts[i % 4])
		var v: Vector3 = ball.linear_velocity
		v = v - upd * v.dot(upd)
		if v.length() > 1.0 and v.normalized().dot(expect) > 0.85:
			ok_n += 1
		await _steps(10)
	_measure("T4d 四方向所想即所动: %d/20(dot>0.85)" % ok_n)
	_check("T4d 四方向 20 次全对(3.0 T4 标准)", ok_n == 20)

	if fails > 0:
		_finish(4, "T4 未过")
		return

	_finish(9, "全过")

## 极点驾驶:视线先水平朝 level_dir 再转到正下(-90)/正上(+90),按 W 以 1.5 m/s 限速
## 直行 secs 秒,返回 {wobble: 相对 1.5s 基准向的最大偏角°, dist: 水平位移 m}
func _pole_drive(start: Vector3, level_dir: Vector3, pitch_to: float, secs: float) -> Dictionary:
	await _place(start, level_dir.normalized())
	cam_rig.set_view_dir(level_dir.normalized())    # 屏幕上的水平指向由此定
	await _steps(2)
	cam_rig._orbit = cam_rig._orbit.rotated(cam_rig._orbit.x, deg_to_rad(pitch_to))
	await _steps(2)
	# ⚠️ 限速伺服跑在 physics_frame await 里,而负载重时一次 await 间引擎会补跑多个物理步
	# (7.0 教训的新变体)——13.0 accel=100 在两个未限速步内就把球推到 4.8 m/s,10s 冲出
	# 平地块爬上 R30 弧被弯出 46° 假波动(整套件跑到 T4 已实时落后,独立跑不复现)。
	# 方向性探针与推力大小无关:压 accel 让补步漂移 ≤0.1 m/s,伺服对补步免疫。
	var accel0: float = ball.accel
	ball.accel = 6.0
	var p0: Vector3 = ball.global_position
	Input.action_press("move_forward")
	var ref := Vector3.ZERO
	var wobble := 0.0
	var t0 := Engine.get_physics_frames()
	while _since(t0) < secs:
		await physics_frame
		var upb: Vector3 = -ball.gravity_dir
		var vt: Vector3 = ball.linear_velocity - upb * ball.linear_velocity.dot(upb)
		if vt.length() > 1.5:   # 限速:10s 直线不出平地块(验方向稳定性,不验极速)
			ball.linear_velocity = vt.normalized() * 1.5 \
				+ upb * ball.linear_velocity.dot(upb)
			vt = vt.normalized() * 1.5
		if vt.length() > 1.0:
			if ref == Vector3.ZERO and _since(t0) >= 1.5:
				ref = vt.normalized()
			elif ref != Vector3.ZERO:
				wobble = maxf(wobble, rad_to_deg(vt.normalized().angle_to(ref)))
	Input.action_release("move_forward")
	ball.accel = accel0
	var dp: Vector3 = ball.global_position - p0
	return {"wobble": wobble, "dist": Vector2(dp.x, dp.z).length()}

## 种子伪随机乱拖 n 帧:常态 ±18px/帧 + 每 ~1.5s 一次 ±60px 大甩(可复现)
func _drag_random(rng: RandomNumberGenerator, n: float) -> void:
	for i in int(n):
		var d := Vector2(rng.randf_range(-18.0, 18.0), rng.randf_range(-18.0, 18.0))
		if i % 90 == 89:
			d += Vector2(rng.randf_range(-60.0, 60.0), rng.randf_range(-60.0, 60.0))
		cam_rig._mouse_delta += d
		await physics_frame

## 把球摆到指定位置朝向,清空动力学状态,落稳
func _place(pos: Vector3, head: Vector3) -> void:
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = head
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(25)

## 观测 roll 收敛:返回 {t2:首次≤2°的秒数(-1=未达), omega_max:峰值角速度°/s,
##  omega_jump:单帧角速度最大增量°/s, rebound:收敛前最大回升°}
func _watch_roll(timeout: float) -> Dictionary:
	var t2 := -1.0
	var omega_max := 0.0
	var omega_jump := 0.0
	var rebound := 0.0
	var prev_roll := _roll()
	# 首帧无角速度基线(弹簧可能在观测开始前就已在跑,如甩动途中)——首帧不算"提速"
	var prev_omega := NAN
	var low_water := prev_roll
	var t0 := Engine.get_physics_frames()
	while _since(t0) < timeout:
		await physics_frame
		var r := _roll()
		var omega := (prev_roll - r) * 60.0   # 正=在回正
		omega_max = maxf(omega_max, omega)
		if not is_nan(prev_omega) and omega > prev_omega:
			omega_jump = maxf(omega_jump, omega - prev_omega)
		if r > low_water:
			rebound = maxf(rebound, r - low_water)
		low_water = minf(low_water, r)
		if t2 < 0.0 and r <= 2.0:
			t2 = _since(t0)
		prev_omega = omega
		prev_roll = r
	return {"t2": t2, "omega_max": omega_max, "omega_jump": omega_jump, "rebound": rebound}

## 当前画面滚转:屏幕上与"参考上在⊥视线平面投影"的夹角(°)
func _roll() -> float:
	var view: Vector3 = cam_rig.view_dir()
	var upp: Vector3 = cam_rig._up - view * cam_rig._up.dot(view)
	if upp.length_squared() < 1e-8:
		return 0.0
	return rad_to_deg(acos(clampf(cam_rig._orbit.y.dot(upp.normalized()), -1.0, 1.0)))

func _since(t0: int) -> float:
	return float(Engine.get_physics_frames() - t0) / 60.0

# ================= 场景实现 =================

## 连续喂鼠标增量 n 帧,逐帧统计姿态/位置连续性与过极点计数
func _sweep(delta_px: Vector2, n: int) -> Dictionary:
	var prev_q: Quaternion = cam.global_transform.basis.get_rotation_quaternion()
	var prev_pos: Vector3 = cam.global_position
	var step_min := 1e9
	var step_max := 0.0
	var jump_max := 0.0
	var det_err := 0.0
	var has_nan := false
	var vup_min := 1e9
	var vup_max := -1e9
	var poles := 0        # |视线·up|>0.99 的独立簇数(过顶/过底)
	var zeros := 0        # 视线·up 过零次数(穿水平)
	var in_pole := false
	var prev_vup: float = cam_rig.view_dir().dot(cam_rig._up)
	for i in n:
		cam_rig._mouse_delta += delta_px
		await physics_frame
		var b: Basis = cam.global_transform.basis
		var q: Quaternion = b.get_rotation_quaternion()
		var step := rad_to_deg(prev_q.angle_to(q))
		step_min = minf(step_min, step)
		step_max = maxf(step_max, step)
		prev_q = q
		jump_max = maxf(jump_max, cam.global_position.distance_to(prev_pos))
		prev_pos = cam.global_position
		det_err = maxf(det_err, absf(b.determinant() - 1.0))
		if is_nan(b.z.x) or is_nan(b.y.y):
			has_nan = true
		var vup: float = cam_rig.view_dir().dot(cam_rig._up)
		vup_min = minf(vup_min, vup)
		vup_max = maxf(vup_max, vup)
		if absf(vup) > 0.99:
			if not in_pole:
				poles += 1
				in_pole = true
		else:
			in_pole = false
		if signf(vup) != signf(prev_vup) and absf(vup - prev_vup) < 0.2:
			zeros += 1
		prev_vup = vup
	return {"step_min": step_min, "step_max": step_max, "jump_max": jump_max,
		"det_err": det_err, "nan": has_nan, "poles": poles, "zeros": zeros,
		"vup_drift": vup_max - vup_min}

# ================= 工具 =================
func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _reset_flat() -> void:
	ball.global_position = Vector3(-10, 1, 0)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = Vector3(1, 0, 0)
	ball.clear_surface_state()
	cam_rig.set_view_dir(Vector3(1, -0.32, 0).normalized())   # ≈默认俯仰(18°)的视向
	await _steps(25)

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	print(("  ✓ " if ok else "  ✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)

func _finish(code_if_fail: int, tag: String) -> void:
	print("\n===== 自由视角验收汇总(%s)=====" % tag)
	for line in report:
		print(line)
	print("硬失败 %d 项" % fails)
	quit(code_if_fail if fails > 0 else 0)
