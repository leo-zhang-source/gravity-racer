extends SceneTree
## 改进计划14.0 验收(串行门禁):
##   T2 方案甲修复(空中操控面=⊥相机屏幕上,所见即所按)
##   T3 垂直漂移禁令断言(输入通道分轴禁令,双场景 + 歪斜桩红灯自证)
## (任务1 取证=test/_forensic_air14.gd;3.0 T4"所想即所动"回归由 _verify_freecam T4d 覆盖)
## 用法: <Godot> --headless --path . -s test/_verify_airctrl14.gd   退出码 0=全过 2/3=对应阶段硬败
## ⚠️ Engine.time_scale=1;计时用物理帧。断言采样一律跳过基混合过渡窗(airborne/grounded <0.3s)。

const DRIFT_LIMIT := 0.5   # 计划任务3:纯 WASD 输入通道沿"操控面法线轴"加速度 ≤0.5 m/s²

var ball
var cam_rig
var report: Array[String] = []
var fails := 0
var _scene: Node

func _initialize() -> void:
	Engine.time_scale = 1.0
	_scene = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	root.add_child(_scene)
	_bind()
	_run()

func _bind() -> void:
	ball = _scene.get_node("Ball")
	cam_rig = _scene.get_node("CameraRig")
	ball.autopilot = false

func _swap_scene(path: String) -> void:
	_scene.queue_free()
	await _steps(2)
	_scene = (load(path) as PackedScene).instantiate()
	root.add_child(_scene)
	_bind()
	await _steps(30)

func _run() -> void:
	await _steps(90)

	# ================= T2 · 方案甲修复验收 =================
	print("\n===== T2 空中操控修复(方案甲)=====")
	# a) 歪叶全速飞出按住 W ×3(错相位)。两层断言:
	#  ①输入方向与画面"前"夹角 ≤5°(甲机制直验:所见即所按;修复前=⊥冻结歪重力,20~40°);
	#  ②B场外(磁吸水平分量 <3 m/s²)航向与画面前夹角全程 ≤10°(航向对齐本体)。
	#  场内弯曲角单独记录——那是 13.0 速度闸门把球拉回叶面的合法弯折(无输入对照同样弯),
	#  实际游玩中视线跟着航向走会自然消化;数据交 xizhe(任务4 终验参考)。
	for i in 3:
		var r := await _fly_hold_w(i, 75.0, true)
		_measure("T2a 段%d: 起跳倾角 %.1f° 空中 %d 帧(场外 %d) | 输入vs画面前 峰 %.1f° | 场外航向vs画面前 峰 %.1f° | 场内弯曲(B场) 峰 %.1f° | 输入竖直加速度峰(含0.3s混合窗) %.2f m/s²"
			% [i, r["tilt0"], r["n_air"], r["n_free"], r["in_ang_max"], r["ang_free_max"],
			r["ang_field_max"], r["aiY_max"]])
		_check("T2a 段%d 输入方向=画面前(≤5°,所见即所按)" % i, r["in_ang_max"] <= 5.0)
		_check("T2a 段%d 场外航向与画面前夹角全程 ≤10°" % i, r["ang_free_max"] <= 10.0)
	# b) 空中不操作:输入通道恒零(改动不污染无输入状态,弹道только重力+B场)
	var rb := await _fly_hold_w(3, 60.0, false)
	_measure("T2b 无输入对照: 空中 %d 帧 输入通道峰值 %.4f m/s² 移动基输出恒零=%s"
		% [rb["n_air"], rb["ai_len_max"], rb["mv_zero"]])
	_check("T2b 空中不操作:输入通道恒零(轨迹=纯弹道+B场)",
		rb["ai_len_max"] < 1e-6 and bool(rb["mv_zero"]))

	if fails > 0:
		_finish(2, "T2 未过")
		return

	# ================= T3 · 垂直漂移禁令断言 =================
	print("\n===== T3 垂直漂移禁令(输入通道分轴断言)=====")
	# 骨架场景 ―― ①贴歪叶按W:沿重力轴 ≤0.5;②歪叶起跳空中按W(视线水平):
	# 沿屏幕上轴 ≤0.5(甲规范:画面里的上下=cam_up) 且 世界竖直 ≤0.5(视线水平前提下的直感版)
	var g1 := await _ground_drive_probe()
	_measure("T3① 贴歪叶按W(倾角 %.1f°): 输入·重力轴 峰 %.3f m/s²" % [g1["tilt"], g1["along_g"]])
	_check("T3① 贴面输入不沿重力漂(≤0.5)", g1["along_g"] <= DRIFT_LIMIT)
	var a1 := await _air_drive_probe(0.0)
	_measure("T3② 歪叶空中按W(视线水平): 输入·屏幕上轴 峰 %.3f | 输入·世界竖直 峰 %.3f m/s²"
		% [a1["along_su"], a1["along_y"]])
	_check("T3② 空中输入不沿画面上下漂(≤0.5)", a1["along_su"] <= DRIFT_LIMIT)
	_check("T3② 空中输入不沿世界竖直漂(视线水平,≤0.5)——'空中不能上下移动'",
		a1["along_y"] <= DRIFT_LIMIT)

	# 红灯桩:注入 15° 歪斜移动基 → 断言必须抓得出(防形同虚设)
	var a2 := await _air_drive_probe(deg_to_rad(15.0))
	_measure("T3③ 红灯桩(空中注入15°歪斜): 输入·屏幕上轴 峰 %.3f m/s²(期望 >0.5 被抓)" % a2["along_su"])
	_check("T3③ 歪斜桩被断言抓出(红灯有效)", a2["along_su"] > DRIFT_LIMIT)

	# 游乐场场景 ―― ④平地按W;⑤翻上墙B沿墙按W(重力=+X);⑥驶下台沿空中按W(视线水平)
	await _swap_scene("res://scenes/playground.tscn")
	var g2 := await _flat_probe(deg_to_rad(0.0))
	_measure("T3④ 游乐场平地按W: 输入·重力轴 峰 %.3f m/s²" % g2["along_g"])
	_check("T3④ 平地输入不沿重力漂(≤0.5)", g2["along_g"] <= DRIFT_LIMIT)
	var g2s := await _flat_probe(deg_to_rad(15.0))
	_measure("T3⑤ 红灯桩(平地注入15°歪斜): 输入·重力轴 峰 %.3f m/s²(期望 >0.5)" % g2s["along_g"])
	_check("T3⑤ 平地歪斜桩被抓出(红灯有效)", g2s["along_g"] > DRIFT_LIMIT)
	var w1 := await _wall_probe()
	_measure("T3⑥ 墙面行驶按W(重力=%s): 输入·重力轴 峰 %.3f m/s²" % [str(w1["g"]), w1["along_g"]])
	_check("T3⑥ 墙面输入不沿墙法线漂(≤0.5;爬墙=切向合法)", w1["along_g"] <= DRIFT_LIMIT)
	var s1 := await _step_air_probe()
	_measure("T3⑦ 驶下台沿空中按W(视线水平): 输入·屏幕上 峰 %.3f | 世界竖直 峰 %.3f m/s²"
		% [s1["along_su"], s1["along_y"]])
	_check("T3⑦ 游乐场空中输入不上下漂(双轴 ≤0.5)",
		s1["along_su"] <= DRIFT_LIMIT and s1["along_y"] <= DRIFT_LIMIT)

	if fails > 0:
		_finish(3, "T3 未过")
		return
	_finish(9, "全过")

# ================= 场景实现 =================

## 歪叶起跳+空中(按/不按)W:返回航向-画面夹角与输入通道统计。
## 视线在起跳瞬间对准实际起飞航向的水平向(玩家看着自己飞出的方向,自然姿态)——
## 修复前:空中输入被压进⊥冻结歪重力面,会把航向从画面前越推越歪(夹角发散);
## 修复后(方案甲):输入=画面前,夹角全程 ≤10°。75 m/s 动量下 25 m/s² 推力转向
## 仅 6.6°/s,若起跳航向本身偏离画面前(歪切面剪切),任何方案都无法在滞空内拐回——
## 故对齐起点、断言"不发散",判别力等价且"全程"字面可测。
func _fly_hold_w(i: int, spd: float, hold: bool) -> Dictionary:
	ball.reset()
	await _steps(60 + i * 100)
	var d_i := Vector3(1, 0, 0).rotated(Vector3.UP, deg_to_rad(72.0 * i))
	var up_l: Vector3 = -ball.gravity_dir
	var tilt0 := rad_to_deg(ball.gravity_dir.angle_to(Vector3.DOWN))
	var tang := (d_i - up_l * d_i.dot(up_l)).normalized()
	var launch_v: Vector3 = ball._platform_vel + tang * spd + up_l * 20.0
	var head_h := Vector3(launch_v.x, 0, launch_v.z).normalized()
	cam_rig.set_view_dir(head_h)   # 视线=起飞航向水平向
	await _steps(1)
	ball.linear_velocity = launch_v
	if hold:
		Input.action_press("move_forward")
	var in_ang_max := 0.0     # 输入方向 vs 画面前(过 0.3s 基混合窗后)
	var ang_free_max := 0.0   # 场外航向 vs 画面前
	var ang_field_max := 0.0  # 场内弯曲(记录,不断言)
	var aiY_max := 0.0
	var ai_len_max := 0.0
	var mv_zero := true
	var n_air := 0
	var n_free := 0
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 2.2:
		await physics_frame
		if ball.grounded and _since(t0) > 0.3:
			break
		if not ball.grounded and ball.airborne_time > 0.15:
			n_air += 1
			var a := _ang_h(ball.linear_velocity, cam_rig.view_dir())
			var mag_h := Vector3(ball.acc_mag.x, 0, ball.acc_mag.z).length()
			if mag_h < 3.0:
				n_free += 1
				ang_free_max = maxf(ang_free_max, a)
			else:
				ang_field_max = maxf(ang_field_max, a)
			if ball.airborne_time > 0.3 and ball.move_dir_out != Vector3.ZERO:
				in_ang_max = maxf(in_ang_max, _ang_h(ball.move_dir_out, cam_rig.view_dir()))
			aiY_max = maxf(aiY_max, absf(ball.acc_input.y))
			ai_len_max = maxf(ai_len_max, ball.acc_input.length())
			if ball.move_dir_out != Vector3.ZERO:
				mv_zero = false
	Input.action_release("move_forward")
	return {"tilt0": tilt0, "n_air": n_air, "n_free": n_free, "in_ang_max": in_ang_max,
		"ang_free_max": ang_free_max, "ang_field_max": ang_field_max,
		"aiY_max": aiY_max, "ai_len_max": ai_len_max, "mv_zero": mv_zero}

## 贴歪叶按W:输入通道沿重力轴分量峰值。
## ⚠️ 采样门=连续贴面 ≥0.3s(跳过落面基混合过渡窗,计划明写 0.2s 过渡属方案甲配套)+
## 水平限速 8(13.0 速度域 accel=100,1.5s 就冲出叶棱/场地,采到的全是落面过渡帧)。
func _ground_drive_probe() -> Dictionary:
	ball.reset()
	await _steps(80)
	cam_rig.set_view_dir(Vector3(1, 0, 0))
	await _steps(2)
	var along_g := 0.0
	var tilt := rad_to_deg(ball.gravity_dir.angle_to(Vector3.DOWN))
	var stable := 0
	Input.action_press("move_forward")
	for f in 90:
		await physics_frame
		_cap_tan_speed(8.0)
		stable = stable + 1 if ball.grounded else 0
		if stable >= 18:
			along_g = maxf(along_g, absf(ball.acc_input.dot(ball.gravity_dir)))
	Input.action_release("move_forward")
	return {"along_g": along_g, "tilt": tilt}

## 水平(切向)限速伺服:只钳大小不动方向,防 13.0 速度域把贴面测试冲出几何
func _cap_tan_speed(cap: float) -> void:
	var up: Vector3 = -ball.gravity_dir
	var vt: Vector3 = ball.linear_velocity - up * ball.linear_velocity.dot(up)
	if vt.length() > cap:
		ball.linear_velocity = vt.normalized() * cap + up * ball.linear_velocity.dot(up)

## 歪叶起跳→空中视线水平按W(可注入歪斜桩):输入沿屏幕上/世界竖直峰值
func _air_drive_probe(skew: float) -> Dictionary:
	ball.reset()
	await _steps(70)
	var d := Vector3(0, 0, 1)
	cam_rig.set_view_dir(d)
	await _steps(2)
	var up_l: Vector3 = -ball.gravity_dir
	var tang := (d - up_l * d.dot(up_l)).normalized()
	ball.linear_velocity = ball._platform_vel + tang * 55.0 + up_l * 14.0
	ball.debug_skew_move = skew
	var along_su := 0.0
	var along_y := 0.0
	var t0 := Engine.get_physics_frames()
	Input.action_press("move_forward")
	while _since(t0) < 2.0:
		await physics_frame
		if ball.grounded and _since(t0) > 0.3:
			break
		cam_rig.set_view_dir(Vector3(d.x, 0, d.z))   # 视线保持水平(玩家以世界地标定向的典型姿态)
		if not ball.grounded and ball.airborne_time > 0.3:   # 跳过基混合过渡窗
			along_su = maxf(along_su, absf(ball.acc_input.dot(ball.cam_up)))
			along_y = maxf(along_y, absf(ball.acc_input.y))
	Input.action_release("move_forward")
	ball.debug_skew_move = 0.0
	return {"along_su": along_su, "along_y": along_y}

## 游乐场平地按W(可注入歪斜桩)
func _flat_probe(skew: float) -> Dictionary:
	await _place(Vector3(-18, 1, -8), Vector3(1, 0, 0))
	cam_rig.set_view_dir(Vector3(1, -0.32, 0).normalized())
	await _steps(2)
	ball.debug_skew_move = skew
	var along_g := 0.0
	var stable := 0
	Input.action_press("move_forward")
	for f in 80:
		await physics_frame
		_cap_tan_speed(8.0)
		stable = stable + 1 if ball.grounded else 0
		if stable >= 18:
			along_g = maxf(along_g, absf(ball.acc_input.dot(ball.gravity_dir)))
	Input.action_release("move_forward")
	ball.debug_skew_move = 0.0
	return {"along_g": along_g}

## 翻上墙B沿墙按W:重力=+X 状态下输入沿墙法线分量
func _wall_probe() -> Dictionary:
	await _place(Vector3(14.6, 1, -9), Vector3(1, 0, 0))
	cam_rig.set_view_dir(Vector3(1, -0.2, 0).normalized())
	await _steps(2)
	Input.action_press("move_forward")
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 4.0:
		await physics_frame
		if ball.grounded and ball.gravity_dir.dot(Vector3(1, 0, 0)) > 0.98:
			break
	var along_g := 0.0
	var stable := 0
	for f in 60:
		await physics_frame
		_cap_tan_speed(8.0)
		stable = stable + 1 if (ball.grounded and ball.gravity_dir.dot(Vector3(1, 0, 0)) > 0.9) else 0
		if stable >= 18:
			along_g = maxf(along_g, absf(ball.acc_input.dot(ball.gravity_dir)))
	Input.action_release("move_forward")
	return {"along_g": along_g, "g": ball.gravity_dir.snappedf(0.01)}

## 游乐场驶下台沿→空中按W(视线水平)
func _step_air_probe() -> Dictionary:
	await _place(Vector3(19, 2.6, 12.5), Vector3(0, 0, 1))
	cam_rig.set_view_dir(Vector3(0, 0, 1))
	await _steps(2)
	var along_su := 0.0
	var along_y := 0.0
	Input.action_press("move_forward")
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		cam_rig.set_view_dir(Vector3(0, 0, 1))
		if not ball.grounded and ball.airborne_time > 0.3:
			along_su = maxf(along_su, absf(ball.acc_input.dot(ball.cam_up)))
			along_y = maxf(along_y, absf(ball.acc_input.y))
		if ball.global_position.y < 0.8 and ball.grounded:
			break
	Input.action_release("move_forward")
	return {"along_su": along_su, "along_y": along_y}

# ================= 工具 =================
func _ang_h(a: Vector3, b: Vector3) -> float:
	var ah := Vector3(a.x, 0, a.z)
	var bh := Vector3(b.x, 0, b.z)
	if ah.length_squared() < 1e-6 or bh.length_squared() < 1e-6:
		return 0.0
	return rad_to_deg(ah.normalized().angle_to(bh.normalized()))

func _place(pos: Vector3, head: Vector3) -> void:
	ball.global_position = pos
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	ball.gravity_dir = Vector3.DOWN
	ball.heading = head
	ball.airborne_time = 0.0
	ball.clear_surface_state()
	await _steps(25)

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _since(t0: int) -> float:
	return float(Engine.get_physics_frames() - t0) / 60.0

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	print(("  ✓ " if ok else "  ✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)

func _finish(code_if_fail: int, tag: String) -> void:
	print("\n===== 14.0 验收汇总(%s)=====" % tag)
	for line in report:
		print(line)
	print("硬失败 %d 项" % fails)
	quit(code_if_fail if fails > 0 else 0)
