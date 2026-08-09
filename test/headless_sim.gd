extends SceneTree
## 无头冒烟测试:自动驾驶球跑六个场景,量化验证翻面/掉落/回环行为。
## 用法: <Godot可执行文件> --headless --path . -s test/headless_sim.gd
## 退出码 0=全过;非 0=有硬性失败。"·"开头的行是测量值(供参数日志)。
## ⚠️ 计时一律用 Engine.get_physics_frames()(time_scale>1 时 physics_frame
## 信号每渲染帧只发一次,但其间可能跑多个物理步,不能按信号数计时)。

const SCENE := "res://scenes/playground.tscn"

var ball
var cam: Camera3D
var report: Array[String] = []
var fails := 0

# 构图采样(问题清单 #1 验收):球在屏幕上的归一化位置范围 + 相机嵌入几何计数
var frame_min := Vector2(INF, INF)
var frame_max := Vector2(-INF, -INF)
var frame_out := 0     # 超出中带 [0.2,0.8]×[0.15,0.85] 的采样数
var frame_total := 0
var cam_clip := 0      # 球→相机连线被几何隔断的采样数
var _roam_min := Vector3(INF, INF, INF)
var _roam_max := Vector3(-INF, -INF, -INF)

func _initialize() -> void:
	Engine.time_scale = 1.0   # 保持 1:1——time_scale>1 时观测到力被放大(≈×1.4),不可用于验证
	var scene: Node = (load(SCENE) as PackedScene).instantiate()
	root.add_child(scene)
	ball = scene.get_node("Ball")
	cam = scene.get_node("CameraRig/Camera3D")
	ball.autopilot = true
	_run()

func _run() -> void:
	await _steps(30)
	_check("回环单元已注入球", ball.wrap_half.x != INF)
	if ball.wrap_half.x != INF:
		_measure("世界单元 = %s(场地约 48×12×34)" % str((ball.wrap_half * 2.0).snappedf(0.1)))
		_check("世界单元覆盖全场(#2:X>48 Y>12 Z>34)",
			ball.wrap_half.x > 24.0 and ball.wrap_half.y > 6.0 and ball.wrap_half.z > 17.0)

	await _phase_flat()
	await _phase_roam()
	await _phase_flip_wall_a()
	await _phase_flip_wall_b()
	await _phase_gully()
	await _phase_south_edge()
	await _phase_step()
	await _phase_wall_park()
	await _phase_slow_edges()
	await _phase_void_column()

	# 构图验收汇总(#1)
	_check("构图:采样系统正常工作(样本 >200,防传感器静默失效假绿)", frame_total > 200)
	if frame_total > 0:
		_measure("构图:球屏幕位置范围 x[%.2f,%.2f] y[%.2f,%.2f],采样 %d,出带 %d,视线隔断 %d"
			% [frame_min.x, frame_max.x, frame_min.y, frame_max.y, frame_total, frame_out, cam_clip])
		_check("构图:球位置出带率 <5%(#1 验收)", frame_out < frame_total * 0.05)
		# #1 原 bug 是相机持续陷在墙里(几百帧);台阶跌落等薄边缘擦挡是 1-2 帧瞬态,
		# 下帧即绕过。阈值 1% 仍能抓住"持续穿墙",放过固有几何遮挡瞬态。
		_check("构图:相机视线极少被隔断 <1%(#1:无持续穿墙)", cam_clip < frame_total * 0.01)

	print("\n===== 无头冒烟测试结果 =====")
	for line in report:
		print(line)
	print("失败 %d 项" % fails)
	quit(1 if fails > 0 else 0)

## 采一次构图样本:球的屏幕归一化位置 + 相机是否嵌进碰撞几何
func _sample_framing() -> void:
	var vs := Vector2(root.size)
	if vs.x < 1.0 or cam == null:
		return
	var n := cam.unproject_position(ball.global_position) / vs
	frame_total += 1
	frame_min = frame_min.min(n)
	frame_max = frame_max.max(n)
	if n.x < 0.2 or n.x > 0.8 or n.y < 0.15 or n.y > 0.85:
		frame_out += 1
	# 穿帮检测:球→相机连线被几何隔断(=相机在墙后/嵌在几何里)即穿帮。
	# ⚠️ 不能用以相机为中心的 intersect_shape:CSG 碰撞体是空心背面剔除网格,
	# 探针完全嵌进几何内部时反而 0 命中(评审实测),射线跨面才可靠。
	var q := PhysicsRayQueryParameters3D.create(
		ball.global_position, cam.global_position, 1, [ball.get_rid()])
	var hit := cam.get_world_3d().direct_space_state.intersect_ray(q)
	if hit:
		cam_clip += 1
		if cam_clip <= 3:
			_measure("  ⚠ 视线隔断 #%d:球%s 重力%s 离面%.1fs 命中%s" % [cam_clip,
				str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.1)),
				ball.airborne_time, str((hit["position"] as Vector3).snappedf(0.1))])

# ―― 场景 1b:绕圈 20 秒(#2 验收:正常行驶回环计数不变) ――
func _phase_roam() -> void:
	await _place(Vector3(-12, 1, -2), Vector3(1, 0, 0))
	var w0: int = ball.wrap_count
	ball.auto_throttle = 0.18  # 圆半径≈5m(13.0 accel 30→100:等效推力 0.6×30≈0.18×100,维持原圆)
	ball.auto_steer = 1.0
	var ground_ok := 0
	var total := 0
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 20.0:
		await physics_frame
		total += 1
		if ball.grounded:
			ground_ok += 1
		_roam_min = _roam_min.min(ball.global_position)
		_roam_max = _roam_max.max(ball.global_position)
		if total % 5 == 0:
			_sample_framing()
	ball.auto_steer = 0.0
	ball.auto_throttle = 0.0
	_measure("绕圈 20s:贴地率 %.0f%%,回环 +%d,轨迹范围 x%.1f z%.1f m"
		% [100.0 * ground_ok / total, ball.wrap_count - w0,
		_roam_max.x - _roam_min.x, _roam_max.z - _roam_min.z])
	_check("绕圈:回环计数不变(#2 验收)", ball.wrap_count == w0)
	_check("绕圈:全程贴地 ≥95%", ground_ok >= int(total * 0.95))
	_check("绕圈:确实在移动绕圈(轨迹范围 ≥6m,防原地不动假绿)",
		_roam_max.x - _roam_min.x > 6.0 and _roam_max.z - _roam_min.z > 6.0)
	# 13.0 场地拓宽(东场至 x50、墙加高 22/38)→ 场地中心 (0,4,1)→(13,18,1)
	_check("绕圈:wrap_center 在场地中心附近", ball.wrap_center.distance_to(Vector3(13, 18, 1)) < 2.0)

# ―― 场景 1:平地加速 ――
func _phase_flat() -> void:
	await _place(Vector3(-23, 1, -10), Vector3(1, 0, 0))
	ball.auto_throttle = 1.0
	var ok_ground := true
	for i in 3:
		await _steps(15)
		_measure("平地 t=%.2fs  x=%.1f y=%.2f  速度 %.1f  %s" % [
			(i + 1) * 0.25, ball.global_position.x, ball.global_position.y,
			ball.speed, "贴地" if ball.grounded else "离面!"])
		ok_ground = ok_ground and ball.grounded
	_check("平地:0.75s 内速度 >12 m/s", ball.speed > 12.0)
	_check("平地:全程贴地且重力向下", ok_ground and ball.gravity_dir.dot(Vector3.DOWN) > 0.99)
	ball.auto_throttle = 0.0

## 通用翻面测量:全油门驶向弧墙,直至重力≈new_gravity 且贴面。
## 返回 [ok, 保持率, 弧前, 弧后, 中间帧数]——中间帧数是"重力连续旋转"的
## 直接证据(#5 验收):真过弧应有 ≥3 帧处于新旧朝向之间;直角硬切只有 0-1 帧。
func _flip_run(start: Vector3, head: Vector3, new_gravity: Vector3, timeout: float) -> Array:
	await _place(start, head)
	ball.trace.clear()
	ball.trace_enabled = true
	ball.auto_throttle = 1.0
	var v_before := 0.0
	var flipped := false
	var mid_frames := 0
	var t0 := Engine.get_physics_frames()
	while _since(t0) < timeout:
		await physics_frame
		_sample_framing()
		var d_down: float = ball.gravity_dir.dot(Vector3.DOWN)
		var d_new: float = ball.gravity_dir.dot(new_gravity)
		if d_down > 0.99:
			v_before = maxf(v_before, ball.speed)   # 地面段:记撞弧前峰值速度
		elif d_down < 0.98 and d_new < 0.98:
			mid_frames += 1   # 处于两朝向之间=正在过弧(0.98:别把过渡头尾帧排除掉)
		if d_new > 0.995 and ball.grounded:
			flipped = true   # 0.995:重力已完全转到新面,而非弧中途
			break
	ball.trace_enabled = false
	var retention: float = ball.speed / maxf(v_before, 0.01) if flipped else 0.0
	return [flipped, retention, v_before, ball.speed, mid_frames]

## 翻面失败或保持率过低时,把球的逐步遥测倒出来(只保留重力变化前后的窗口)
func _dump_trace(tag: String) -> void:
	var lines: Array = ball.trace
	var first_change := -1
	for i in lines.size():
		if not (lines[i] as String).contains("g=(0.0, -1.0, 0.0)"):
			first_change = i
			break
	if first_change < 0:
		return
	var lo: int = maxi(0, first_change - 3)
	var hi: int = mini(lines.size(), first_change + 14)
	for i in range(lo, hi):
		_measure("  [%s] %s" % [tag, lines[i]])

# ―― 场景 2:急弧翻面(墙A,R1.5)→ 爬墙 → 顶棱飞出 → 回环落回 ――
func _phase_flip_wall_a() -> void:
	var r: Array = await _flip_run(Vector3(-14, 1, -6), Vector3(0, 0, 1), Vector3(0, 0, 1), 4.0)
	_check("翻面R1.5:撞内折角后重力转为 +Z(墙即地面)", r[0])
	if r[0]:
		_measure("翻面R1.5 速度保持率 %.0f%%(弧前 %.1f → 上墙 %.1f m/s),过弧中间帧 %d" % [r[1] * 100.0, r[2], r[3], r[4]])
		_check("翻面R1.5:速度保持 ≥60%", r[1] >= 0.6)
		_check("翻面R1.5:重力连续旋转(中间帧≥3,直角硬切=0~1)", r[4] >= 3)
	if not r[0] or r[1] < 0.6 or r[4] < 3:
		_dump_trace("R1.5")

	# 继续爬到墙顶,从凸棱真正飞出(离面 >0.2s,排除弧-墙交界的微腾空)
	var t0 := Engine.get_physics_frames()
	while ball.airborne_time < 0.2 and _since(t0) < 3.0:
		await physics_frame
	_check("爬墙到顶后从凸棱飞出(离面 >0.2s)", ball.airborne_time >= 0.2)
	ball.auto_throttle = 0.0
	var w0: int = ball.wrap_count
	# 顶棱=凸棱水平飞出:离墙时重力冻结在墙面法线(+Z,世界水平),球没有向下分量→水平漂移、
	# 多次回环,只能靠 空中操控(玩家) 或 AFK 救援(兜底)带回。设计已决"不处理"的已知长飞。
	# ⚠️ 修复计划7.0:弧解析法线消除了 24 面片台阶对切向速度的人为损耗(过渡输运更干净),球上墙
	# 更快、出顶更快,叠加 6.0 变宽的水平空柱,此 AFK 长飞的落回时长变得又长又混沌(实测同样上墙
	# 时速 23.9,落回时长 13s~>30s,对出顶矢量极敏感)。故不再断言固定时限(混沌会假红);落回
	# 时长仅记录。玩家有空中操控,此长飞仅影响纯 AFK,可玩性留 T4 定夺。
	# ⚠️ 混沌的另一翼(9.0 全向脚下吸后实测):部分出顶矢量 ~6s 就自行落回(<rescue_after=7s,
	# 救援没机会介入)——"自己落回"同样是健康结局,只断言"救援介入"会把它误判失败。
	# 设计不变量收敛为:落回 OR 救援介入(=纯 AFK 不静默卡死),二者满足其一即过。
	var back := -1.0
	var rescue_seen := false
	var t1 := Engine.get_physics_frames()
	while _since(t1) < 45.0:
		await physics_frame
		if ball.rescue_active:
			rescue_seen = true
		if ball.grounded and _since(t1) > 0.5:
			back = _since(t1)
			break
	_measure("顶棱飞出:落回 %s,回环 +%d,救援介入=%s,末位置 %s,末重力 %s"
		% ["%.1fs" % back if back >= 0.0 else ">45s(纯AFK混沌长飞)", ball.wrap_count - w0,
		rescue_seen, str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("顶棱飞出:落回或AFK救援介入(不变量:纯AFK不静默卡死;玩家可空中操控自救)",
		back >= 0.0 or rescue_seen)

# ―― 场景 2b:缓弧翻面对比(墙B,R3.0;东地面起步,短助跑) ――
func _phase_flip_wall_b() -> void:
	var r: Array = await _flip_run(Vector3(14.6, 1, -9), Vector3(1, 0, 0), Vector3(1, 0, 0), 4.0)
	_check("翻面R3.0:撞墙B后重力转为 +X", r[0])
	if r[0]:
		_measure("翻面R3.0 速度保持率 %.0f%%(弧前 %.1f → 上墙 %.1f m/s),过弧中间帧 %d" % [r[1] * 100.0, r[2], r[3], r[4]])
		_check("翻面R3.0:速度保持 ≥60%", r[1] >= 0.6)
		_check("翻面R3.0:重力连续旋转(中间帧≥3;缓弧应多于急弧)", r[4] >= 3)
	if not r[0] or r[1] < 0.6 or r[4] < 3:
		_dump_trace("R3.0")
	ball.auto_throttle = 0.0

# ―― 场景 3:中速冲沟壑(断头)→ 穿循环空间落对面 ――
# 注意速度窗口:高速(≥20)会撞上对面沟壁被接住(也合法),中速(~15)
# 才会从沟壁下方穿过、走垂直回环落到对面地面上——这正是"沟壑=电梯"。
func _phase_gully() -> void:
	await _place(Vector3(-1, 1, 0), Vector3(1, 0, 0))   # 5m 助跑 ≈ 15 m/s 入沟
	var w0: int = ball.wrap_count
	ball.auto_throttle = 1.0
	var t0 := Engine.get_physics_frames()
	while ball.grounded and _since(t0) < 2.0:
		await physics_frame
	_check("沟壑:驶出边缘后离面(凸棱=飞出)", not ball.grounded)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("沟壑:%.1fs 回到面上,坠落 %.1fs,回环 +%d,落点 %s,重力 %s"
		% [back, ball.last_fall_time, ball.wrap_count - w0,
		str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("沟壑:15s 内回到可行驶面", back >= 0.0)
	# 13.0 连带:B 射程 12m ≥ 沟半宽 5m ⇒ 坠沟必被沟壁吸挂(9.0 目标行为的强化),
	# "沟壑=电梯"(穿循环空间)在现参数下不再可达——壁挂也判合法,原电梯判据留档注释。
	# 若 xizhe 要保电梯玩法:沟加宽 >2×射程+球径(≈25m+)或沟壁对 B 场豁免(任务5 缝隙豁免思路)。
	var wall_caught: bool = ball.grounded and ball.gravity_dir.dot(Vector3.DOWN) < 0.9
	_check("沟壑:穿循环空间(回环≥1)或被沟壁吸挂(13.0 壁挂通道)",
		ball.wrap_count - w0 >= 1 or wall_caught)

# ―― 场景 4:南侧开放边缘驶出 ――
# 回环缝隙仅 0.3m:出界→回绕→被对侧几何接住可在 1 个物理步内完成,
# 轮询未必能看到"离面"瞬间,故以"重力方向被改变"为驶出成功的判据。
func _phase_south_edge() -> void:
	await _place(Vector3(-10, 1, -10), Vector3(0, 0, -1))
	var w0: int = ball.wrap_count
	ball.auto_throttle = 1.0
	var left := false
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		if not ball.grounded or ball.gravity_dir.dot(Vector3.DOWN) < 0.99:
			left = true
			break
	_check("侧缘:驶出边缘(离面或被新面接住)", left)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("侧缘:%.1fs 回到面上,回环 +%d,落点 %s,重力 %s"
		% [back, ball.wrap_count - w0, str(ball.global_position.snappedf(0.1)),
		str(ball.gravity_dir.snappedf(0.01))])
	_check("侧缘:15s 内回到可行驶面", back >= 0.0)
	_check("侧缘:确实发生了回环瞬移(防重力抖动误报驶出)", ball.wrap_count - w0 >= 1)

# ―― 场景 5:小弧(R0.75)上台立面 + 台阶跌落(原语表:小落差凸棱,下方即有面) ――
func _phase_step() -> void:
	# 5a 上台:全油门撞小弧(半油门在 45° 处切向重力分量 > 驱动力,会挂在弧上)
	await _place(Vector3(19, 1, -2), Vector3(0, 0, 1))
	# 13.0 accel 30→100:全油会以 ~40m/s 撞弧、~37m/s 射出台顶(冻结的水平重力永不下落,
	# 7.0 顶棱混沌被速度域放大);0.3=旧全油等效推力 30 m/s²,保"上台"原语工况
	ball.auto_throttle = 0.3
	var flipped := false
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		if ball.gravity_dir.dot(Vector3(0, 0, 1)) > 0.9:
			flipped = true
			break
	_check("台阶:小弧翻上台阶立面", flipped)
	ball.auto_throttle = 0.0
	var back := await _wait_grounded(15.0)
	_measure("台阶上台:%.1fs 后稳定,落点 %s,重力 %s"
		% [back, str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("台阶上台:15s 内回到可行驶面", back >= 0.0)

	# 5b 跌落:从台面缓速驶下北沿,2m 小落差,应落在正下方地面条带(z∈[16,18]),
	# 不经过回环——这才是原语表"低风险飞出教学"的本义(快速冲下会飞过条带走回环,合法但非本测)
	await _place(Vector3(19, 2.6, 12.5), Vector3(0, 0, 1))
	var w1: int = ball.wrap_count
	ball.auto_throttle = 0.25
	var fell := false
	t0 = Engine.get_physics_frames()
	while _since(t0) < 3.0:
		await physics_frame
		if not ball.grounded and ball.airborne_time > 0.1:
			fell = true
			break
	_check("台阶跌落:驶下台沿后离面(低风险飞出)", fell)
	ball.auto_throttle = 0.0
	back = await _wait_grounded(10.0)
	_measure("台阶跌落:%.1fs 落回,坠落 %.2fs,落点 %s,重力 %s" % [back, ball.last_fall_time,
		str(ball.global_position.snappedf(0.1)), str(ball.gravity_dir.snappedf(0.01))])
	_check("台阶跌落:落在正下方地面、重力向下、未经回环(下方即有面)",
		back >= 0.0 and ball.gravity_dir.dot(Vector3.DOWN) > 0.99
		and ball.global_position.y < 1.5 and ball.wrap_count == w1)

# ―― 场景 6:贴墙脚停车、吊臂指向墙(评审复现场景:曾把相机压进墙里) ――
func _phase_wall_park() -> void:
	await _place(Vector3(-14, 1, 13.8), Vector3(0, 0, -1))   # 背对墙A,吊臂朝墙/弧
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 2.0:
		await physics_frame
		_sample_framing()
	_measure("贴墙停车:相机位 %s(墙A占 z[16,18],弧面起于 z≈14.5)"
		% str(cam.global_position.snappedf(0.1)))
	_check("贴墙停车:相机未越过墙面(z<16)", cam.global_position.z < 16.0)

# ―― 场景 7:慢速凸棱 vs 慢速撞墙(T1 修复验收) ――
# 设计师验收:0.3/0.6/1.0 m/s 慢速滚过凸棱 100% 坠落(不卷面);同速撞墙 100% 上墙。
func _phase_slow_edges() -> void:
	var edges := [
		["台阶北棱", Vector3(19, 2.5, 13.3), Vector3(0, 0, 1)],
		["南侧缘", Vector3(-10, 0.5, -15.3), Vector3(0, 0, -1)],
	]
	for spd in [0.3, 0.6, 1.0]:
		for e in edges:
			var r: String = await _servo_roll(e[1], e[2], spd)
			_check("慢速%.1f 滚过%s → 坠落不卷面(重力仍向下)" % [spd, e[0]], r == "fall")
	# 慢速撞墙脚凹弧:关键是凹角"接住"球、绝不误判成凸棱飞出(fall)。
	# 慢速惯性爬不上 R3 弧会停住(timeout),这是真实物理;全速上墙由 flip_wall 覆盖。
	for spd in [0.3, 0.6, 1.0]:
		var r: String = await _servo_roll(Vector3(18, 0.5, -9), Vector3(1, 0, 0), spd)
		_check("慢速%.1f 上墙B脚凹弧 → 不误判凸棱飞出(接住:停住或上墙)" % spd, r != "fall")

## 速度伺服匀速进给到棱/墙,返回结局:"fall"离面坠落 / "climb"重力水平化上墙 / "timeout"
func _servo_roll(pos: Vector3, head: Vector3, spd: float) -> String:
	await _place(pos, head)
	var t0 := Engine.get_physics_frames()
	while _since(t0) < 6.0:
		await physics_frame
		# 仍在原顶面(重力向下)时维持水平匀速进给,垂直分量自由
		if ball.grounded and ball.gravity_dir.dot(Vector3.DOWN) > 0.9:
			ball.linear_velocity = head * spd + Vector3(0, ball.linear_velocity.y, 0)
		if not ball.grounded and ball.airborne_time > 0.2:
			# 9.0 全向后:0.2s 仍在冻结窗(0.3s)内=飞出判定净区;且脚下吸(B=40)使 2m
			# 跌落 ~0.27s 就落地,阈值须早于落地,否则慢滚判 timeout 假红
			return "fall"
		if absf(ball.gravity_dir.y) < 0.5:
			return "climb"
	return "timeout"

# ―― 场景 8:空柱 AFK 救援(T4 验收) ――
# 水平间距拉大后,场地水平范围外的缝隙形成竖直贯通空柱。验收:
#   (a) AFK(无输入)从空柱正上方垂直坠落,≤rescue_after+若干秒内被救回可行驶面;
#   (b) 全程有输入时,救援力绝不介入(rescue_active 恒 false)。
func _phase_void_column() -> void:
	var half_x: float = ball.wrap_half.x    # 单元半宽(统一 U/2)
	# 13.0:东场拓至 x50、中心移 13——缝隙=场地右缘(50)到单元右缘(center+half)之间
	var col_x: float = (50.0 + ball.wrap_center.x + half_x) * 0.5
	# (a) AFK 坠落:放到缝隙正上方,零输入,应触发救援并最终落回
	await _place(Vector3(col_x, 40.0, 0.0), Vector3(0, 0, 1))
	ball.linear_velocity = Vector3.ZERO
	ball.auto_throttle = 0.0
	ball.auto_steer = 0.0
	var rescued_seen := false
	var t0 := Engine.get_physics_frames()
	var landed := -1.0
	while _since(t0) < 30.0:
		await physics_frame
		if ball.rescue_active:
			rescued_seen = true
		if ball.grounded and _since(t0) > 1.0:
			landed = _since(t0)
			break
	_measure("空柱AFK:缝隙x=%.1f,%.1fs 后落回%s,救援触发=%s"
		% [col_x, landed, str(ball.global_position.snappedf(0.1)), rescued_seen])
	_check("空柱AFK:救援触发过(airborne>%.0fs 无输入)" % ball.rescue_after, rescued_seen)
	_check("空柱AFK:最终落回可行驶面(不无限坠落)", landed >= 0.0)

	# (b) 有输入时救援绝不介入
	await _place(Vector3(col_x, 40.0, 0.0), Vector3(0, 0, 1))
	ball.linear_velocity = Vector3.ZERO
	ball.auto_throttle = 1.0    # 持续输入
	var rescue_with_input := false
	t0 = Engine.get_physics_frames()
	while _since(t0) < 12.0:
		await physics_frame
		if ball.rescue_active:
			rescue_with_input = true
			break
	ball.auto_throttle = 0.0
	_check("空柱有输入:救援绝不介入(玩家操控优先)", not rescue_with_input)

# ―― 工具 ――
func _since(t0: int) -> float:
	return float(Engine.get_physics_frames() - t0) / 60.0

func _steps(n: int) -> void:
	var target := Engine.get_physics_frames() + n
	while Engine.get_physics_frames() < target:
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
	ball.clear_surface_state()   # 瞬移后清面检测状态,防上个场景基准残留
	await _steps(25)

## 等待回到面上,返回耗时;超时返回 -1(期间持续采构图样本)
func _wait_grounded(timeout: float) -> float:
	var t0 := Engine.get_physics_frames()
	var i := 0
	while _since(t0) < timeout:
		await physics_frame
		i += 1
		if i % 3 == 0:
			_sample_framing()
		if ball.grounded:
			return _since(t0)
	return -1.0

func _check(desc: String, ok: bool) -> void:
	report.append(("✓ " if ok else "✗ ") + desc)
	if not ok:
		fails += 1

func _measure(desc: String) -> void:
	report.append("· " + desc)
