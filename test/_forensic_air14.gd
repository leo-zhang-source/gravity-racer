extends SceneTree
## 改进计划14.0 · 任务1:空中操控取证(先定罪再动手)。
## 场景=骨架地图:骑歪斜叶片 → 贴叶按W测"移动基与画面前"夹角 → 起跳飞出(重力冻结在
## 歪叶法线)→ 空中按住W 2.5s,逐帧记录 施力分通道(acc_*)/移动基输出/相机视向。
## 回答计划三问:①垂直漂移加速度来源占比(输入基歪斜/B场/平台携带);②"不按视角"时
## 移动基与相机前的实际夹角序列;③主嫌疑是否成立(歪斜重力期间输入产生的世界竖直
## 加速度 >2 m/s² 即定罪)。
## 用法: <Godot> --headless --path . -s test/_forensic_air14.gd   (纯取证,恒退出 0)
## ⚠️ Engine.time_scale=1;计时用物理帧。

var ball
var cam_rig
var report: Array[String] = []

func _initialize() -> void:
	Engine.time_scale = 1.0
	var scene: Node = (load("res://scenes/skeleton_map.tscn") as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	cam_rig = scene.get_node("CameraRig")
	ball.autopilot = false
	_run()

func _run() -> void:
	await _steps(90)   # 出生贴叶落稳(skeleton_wave 同速出生)

	var seg_rows: Array = []   # 每段聚合
	for i in 6:                # 段0-4=空中按W(方向×5),段5=无输入对照
		var hold_w := i < 5
		var spd: float = [40.0, 50.0, 60.0, 70.0, 75.0, 55.0][i]
		var r := await _segment(i, spd, hold_w)
		seg_rows.append(r)
		_measure(("段%d(W%s,横速%.0f): 起跳倾角 %.1f° 空中 %d 帧 | 输入竖直加速度 |均|=%.2f 峰=%.2f m/s² " +
			"| B场竖直 |均|=%.2f | 携带竖直初速 %.2f m/s | 贴叶夹角(移动基vs画面前,水平) 均=%.1f° 峰=%.1f° " +
			"| 空中夹角 均=%.1f° 峰=%.1f°") % [i, "按住" if hold_w else "不按", spd,
			r["tilt0"], r["n_air"], r["aiY_mean"], r["aiY_max"], r["amY_mean"], r["v0y"],
			r["gnd_ang_mean"], r["gnd_ang_max"], r["air_ang_mean"], r["air_ang_max"]])

	# ―― 三问汇总(段0-4)――
	var aiY_all := 0.0
	var amY_all := 0.0
	var aiY_peak := 0.0
	var carry_abs := 0.0
	var n := 0.0
	for k in 5:
		var r: Dictionary = seg_rows[k]
		if int(r["n_air"]) == 0:
			continue
		aiY_all += r["aiY_mean"]
		amY_all += r["amY_mean"]
		aiY_peak = maxf(aiY_peak, r["aiY_max"])
		carry_abs += absf(r["v0y"])
		n += 1.0
	aiY_all /= maxf(n, 1.0)
	amY_all /= maxf(n, 1.0)
	carry_abs /= maxf(n, 1.0)
	var ctrl: Dictionary = seg_rows[5]
	print("\n===== 14.0 任务1 取证结论 =====")
	_measure("问1 垂直漂移加速度来源(空中·歪斜重力帧均值):输入通道 %.2f m/s² vs B场通道 %.2f m/s²(对照段无输入:输入=%.2f,B场=%.2f);平台携带=初速 %.2f m/s(非持续加速度,只决定弹道起点)"
		% [aiY_all, amY_all, ctrl["aiY_mean"], ctrl["amY_mean"], carry_abs])
	_measure("问2 '不按视角'夹角:贴歪叶行驶 均值见各段(移动基被压进歪切面,水平方向亦被斜面剪切);空中段同列")
	var guilty := aiY_peak > 2.0
	_measure("问3 主嫌疑(输入基歪斜)定罪:空中输入竖直加速度峰值 %.2f m/s² %s 2.0 → %s"
		% [aiY_peak, ">" if guilty else "≤", "【定罪】冻结歪重力把操控面拽歪,W 直接产生世界竖直推力" if guilty else "【不成立】需另查次嫌疑"])

	print("\n===== 逐段数据 =====")
	for line in report:
		print(line)
	quit(0)

## 一段取证:贴叶按W采样 → 切向+法向起跳 → 空中(按W/不按)逐帧记录
func _segment(i: int, spd: float, hold_w: bool) -> Dictionary:
	ball.reset()   # 回动出生点(skeleton_wave 每帧刷新,随面同速)
	await _steps(60 + i * 100)   # 落稳+错开行波相位(周期 26.3s,各段 ~1.7s 间隔)

	# 贴叶行驶采样:视线水平朝世界方向 d_i(每段转 72°),按W 1.2s
	var d_i := Vector3(1, 0, 0).rotated(Vector3.UP, deg_to_rad(72.0 * i))
	cam_rig.set_view_dir(d_i)
	await _steps(2)
	var gnd_ang_mean := 0.0
	var gnd_ang_max := 0.0
	var gn := 0
	Input.action_press("move_forward")
	for f in 72:
		await physics_frame
		if ball.grounded and ball.move_dir_out != Vector3.ZERO:
			var a := _ang_h(ball.move_dir_out, cam_rig.view_dir())
			gnd_ang_mean += a
			gnd_ang_max = maxf(gnd_ang_max, a)
			gn += 1
	gnd_ang_mean /= maxf(gn, 1)
	if not hold_w:
		Input.action_release("move_forward")

	# 起跳飞出:沿叶切向 spd + 沿叶法线 14 m/s(重力冻结在歪叶法线=复现"从歪叶片飞出")
	var up_l: Vector3 = -ball.gravity_dir
	var tilt0 := rad_to_deg(ball.gravity_dir.angle_to(Vector3.DOWN))
	var carry_y: float = ball._platform_vel.y   # 平台携带的世界竖直分量(起跳瞬间)
	var tang := (d_i - up_l * d_i.dot(up_l)).normalized()
	ball.linear_velocity = ball._platform_vel + tang * spd + up_l * 14.0
	# 空中记录(最多 2.5s,或落回面上)
	var aiY_mean := 0.0
	var aiY_max := 0.0
	var amY_mean := 0.0
	var air_ang_mean := 0.0
	var air_ang_max := 0.0
	var v0y := INF
	var n_air := 0
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 2.5:
		await physics_frame
		if ball.grounded and _since(t0) > 0.3:
			break
		if not ball.grounded and ball.airborne_time > 0.1:
			if v0y == INF:
				v0y = carry_y   # 携带归因:起跳瞬间平台速度的世界竖直分量
			n_air += 1
			aiY_mean += absf(ball.acc_input.y)
			aiY_max = maxf(aiY_max, absf(ball.acc_input.y))
			amY_mean += absf(ball.acc_mag.y)
			if ball.move_dir_out != Vector3.ZERO:
				var a2 := _ang_h(ball.move_dir_out, cam_rig.view_dir())
				air_ang_mean += a2
				air_ang_max = maxf(air_ang_max, a2)
	Input.action_release("move_forward")
	if n_air > 0:
		aiY_mean /= n_air
		amY_mean /= n_air
		air_ang_mean /= n_air
	if v0y == INF:
		v0y = 0.0
	return {"tilt0": tilt0, "n_air": n_air, "aiY_mean": aiY_mean, "aiY_max": aiY_max,
		"amY_mean": amY_mean, "v0y": v0y, "gnd_ang_mean": gnd_ang_mean,
		"gnd_ang_max": gnd_ang_max, "air_ang_mean": air_ang_mean, "air_ang_max": air_ang_max}

## 两向量的"世界水平面投影"夹角(°)——玩家看到的"画面前"与球实际推进方向的水平偏差
func _ang_h(a: Vector3, b: Vector3) -> float:
	var ah := Vector3(a.x, 0, a.z)
	var bh := Vector3(b.x, 0, b.z)
	if ah.length_squared() < 1e-6 or bh.length_squared() < 1e-6:
		return 0.0
	return rad_to_deg(ah.normalized().angle_to(bh.normalized()))

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
		await physics_frame

func _since(t0: int) -> float:
	return float(Engine.get_physics_frames() - t0) / 60.0

func _measure(desc: String) -> void:
	report.append("· " + desc)
	print("  · " + desc)
