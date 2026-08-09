extends Node3D
## 第三人称鼠标轨道相机(v4:改进计划12.0 无限制自由视角)
## - 姿态 = 轨道基 _orbit(正交 Basis):_orbit.x=屏幕右、_orbit.y=屏幕上、_orbit.z=吊臂方向
##   (焦点→相机,=−视线)。鼠标 X 绕参考上 _up 转整基、Y 绕自身右轴 _orbit.x 转整基,
##   均无钳制——可过头顶/过脚底连续翻转(12.0 任务1;pitch_min/max_deg 已退役)。
## - 为什么不用 look_at 锁 up:视线过 ±90° 极点时与 up 共线,数学退化→画面瞬间 180° 翻滚
##   (万向节奇点)。轨道基让"相机的上"由自身姿态连续演化,极点处无奇异。
## - 参考上 _up 平滑追 -gravity_dir(7.0 阻尼,翻面防眩晕);_up 每转一步,整基做同样旋转
##   (平行输运,12.0:输运对象从 _fwd 标量架构升级为整基,yaw/pitch/roll 全连续)。
## - 每帧把相机屏幕轴注入球(ball.cam_fwd/cam_right/cam_up),WASD 据此相对移动
## - 吊臂球形扫掠防穿墙;贴地滑行=视线截行驶面净高交点(球恒在视轴上);回环瞬移同步平移

@export var ball_path: NodePath

@export_group("视角")
@export var mouse_sensitivity := 0.22   ## 鼠标灵敏度 °/px
@export var invert_y := false           ## 反转俯仰
@export var default_pitch_deg := 18.0   ## 初始俯仰(略高于球;仅初始,运行中无任何钳制)

@export_group("构图")
@export var distance := 7.0             ## 相机到球距离
@export var aim_up := 1.0               ## 视线焦点在球上方偏移(球在画面高度)
@export var fov := 75.0
@export var up_rot_speed_deg := 225.0   ## up 追重力角速度 °/s 上限(大角度;90°翻面≈0.4s;防眩晕核心)
## 修复计划7.0 · T2:up 追重力从"恒速"改"角度成比例阻尼"——大角度封顶 up_rot_speed_deg
## (翻面 0.4s 不回归),小角度按比例衰减(消"单帧完成小跳变"的硬感,给 T1 后残余微步进上保险)。
@export var up_damp_rate := 40.0        ## 比例阻尼增益 /s(越大越接近原恒速、追得越快)
@export var up_rot_min_deg := 45.0      ## up 追重力角速度下限 °/s(防小角度指数拖尾;调小=更柔但收尾慢)

@export_group("翻滚回正(12.0 任务2)")
## 自由过极点必然积累画面滚转(roll)。回正弹簧:视线离极点足够远时,把相机 up 绕视线轴
## 缓慢转向"参考上在⊥视线平面内的投影"——只动 roll,绝不动玩家的 yaw/pitch 意图。
## 极点附近(死区内)完全不回正,否则和玩家抢镜头;死区外 10° 内线性淡入,消介入阶跃。
@export var roll_align_rate := 45.0     ## 回正角速度上限 °/s(角度成比例、封顶;眩晕超标→上调)
@export var pole_deadzone_deg := 25.0   ## 视线与参考上夹角在 [此,180−此] 内才回正

@export_group("遮挡")
@export var collide_margin := 0.35      ## 吊臂扫掠球半径(相机永不穿几何)
@export var recover_speed := 6.0        ## 遮挡解除后臂长恢复速度 m/s
@export var min_arm := 2.5              ## 近景基准:渐隐窗口锚点(12.0:扫掠安全优先可压更近,渐隐补偿;不再硬顶扫掠)
@export var ground_clearance := 0.5     ## 相机离行驶面最小净高:低于则沿面滑(不钻地板)
## 近景球体渐隐(12.0 任务3):臂长 ≤ min_arm+fade_span 时球 alpha 线性降到 fade_alpha_min,
## 拉远即恢复(0.2s 一阶阻尼防闪烁)。只动渲染透明度,不影响物理。
@export var fade_span := 0.5            ## 渐隐窗口宽度 m(min_arm ~ min_arm+此值)
@export var fade_alpha_min := 0.25      ## 压到 min_arm 时的球体 alpha(看得清前方几何)
## 扫掠断言日志(12.0 任务3,测试启用):逐帧记录相机-几何间隙状态。
## 双通道:①球形探测(半径 collide_margin−0.02)命中=硬穿模;②球→相机射线被隔断=
## 相机嵌进几何/躲进墙后(CSG 碰撞体空心+背面剔除,完全嵌入时 shape 探测反而 0 命中,
## 评审实测——跨面射线才可靠,两通道缺一不可)。
@export var log_clearance := false      ## 开=每帧检查并计数(有两次物理查询开销,仅测试开)

var clear_checks := 0        # 日志:已检查帧数
var clear_violations := 0    # 日志:球形间隙 < collide_margin−0.02 的帧数(硬穿模)
var ray_blocked := 0         # 日志:球→相机视线被隔断帧数

# 回正弹簧的内部常数(结构同 up 追重力:比例增益 + 速率下限防指数拖尾)。
# 增益 6.0/s:roll≥7.5° 即封顶 roll_align_rate;下限 30°/s 保小角度收尾干脆。
const ROLL_DAMP_GAIN := 6.0
const ROLL_MIN_RATE := 30.0

var _ball
var _up := Vector3.UP           # 参考上:平滑追 -gravity_dir
var _orbit := Basis()           # 轨道姿态基(相机朝向即此基;列 x/y/z=屏幕右/上/吊臂)
var _mouse_delta := Vector2.ZERO
var _pos := Vector3.ZERO
var _arm_len := -1.0
var _last_ball_pos := Vector3.ZERO
var _probe := SphereShape3D.new()
var _ball_radius := 0.5
var _ball_meshes: Array = []    # 球的全部 MeshInstance3D(主体+转动标记点),渐隐一起动
var _ball_alpha := 1.0          # 渐隐阻尼状态
var _clear_probe := SphereShape3D.new()

@onready var _cam: Camera3D = $Camera3D

func _ready() -> void:
	_ball = get_node_or_null(ball_path)
	_cam.fov = fov
	_probe.radius = collide_margin
	if not _is_headless():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _ball:
		_ball.wrapped.connect(_on_wrapped)
		_pos = _ball.global_position
		_last_ball_pos = _pos
		_ball_radius = _ball.get("_radius") if _ball.get("_radius") != null else 0.5
		for c in _ball.get_children():
			if c is MeshInstance3D:
				_ball_meshes.append(c)
		_up = -_ball.gravity_dir
		# 初始视线:球的初始朝向投到切平面,再压低 default_pitch(相机在球后上方)
		var h: Vector3 = _ball.heading - _up * _ball.heading.dot(_up)
		var f := h.normalized() if h.length_squared() > 1e-4 else _perp(_up)
		var p := deg_to_rad(default_pitch_deg)
		set_view_dir(f * cos(p) - _up * sin(p))

## 按视线方向构造无滚转轨道基(初始化/测试用;up_ref 缺省=当前参考上)。
## 视线与参考上近共线时用当前屏幕上兜底,保持连续不奇异。
func set_view_dir(view: Vector3) -> void:
	var v := view.normalized()
	var upr := _up
	if absf(v.dot(upr)) > 0.999:
		upr = _orbit.y
	_orbit = Basis.looking_at(v, upr)

## 当前视线方向(测试/诊断可读)
func view_dir() -> Vector3:
	return -_orbit.z

func _is_headless() -> bool:
	return DisplayServer.get_name() == "headless"

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_mouse_delta += (event as InputEventMouseMotion).relative
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if not _is_headless():
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and (event as InputEventKey).pressed \
			and (event as InputEventKey).keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _on_wrapped(off: Vector3) -> void:
	_pos += off
	_last_ball_pos += off
	global_position += off
	call_deferred("reset_physics_interpolation")
	_cam.call_deferred("reset_physics_interpolation")

func _physics_process(dt: float) -> void:
	if _ball == null:
		return
	_cam.fov = fov
	_probe.radius = collide_margin

	var bp: Vector3 = _ball.global_position
	var jumped := bp.distance_to(_last_ball_pos) > 8.0
	_last_ball_pos = bp
	_pos = bp

	# 1) 参考上平滑追 -gravity_dir;_up 每转一步,轨道基整基平行输运(12.0:不再只输运
	# 前向量再水平投影正交化——那条旧路在极点退化,是"不能只删钳制"的根因)。
	var target_up: Vector3 = -_ball.gravity_dir
	var new_up := _up
	if jumped:
		new_up = target_up
	else:
		var ang := _up.angle_to(target_up)
		if ang > 1e-5:
			# 修复计划7.0 · T2:角速度 = 角度成比例(阻尼),封顶 up_rot_speed_deg、下限 up_rot_min_deg。
			var omega := clampf(up_damp_rate * ang,
				deg_to_rad(up_rot_min_deg), deg_to_rad(up_rot_speed_deg))
			var t: float = minf(1.0, omega * dt / ang)
			new_up = _up.slerp(target_up, t)
	if _up.dot(new_up) < 0.999999:
		if _up.cross(new_up).length_squared() > 1e-12:
			_orbit = Basis(Quaternion(_up, new_up)) * _orbit
		else:
			# 反平行退化(正对墙撞面 180° 翻):绕自身右轴翻半圈,屏幕左右不换向
			_orbit = Basis(Quaternion(_orbit.x, PI)) * _orbit
	_up = new_up.normalized()

	# 2) 应用鼠标:X 绕参考上转整基(yaw),Y 绕自身右轴转整基(pitch)。无钳制。
	# 鼠标上滑(relative.y<0)→ 视角向上;下滑向下(与 v3 手感一致)。
	var yaw := deg_to_rad(-_mouse_delta.x * mouse_sensitivity)
	var pitch_d := deg_to_rad(_mouse_delta.y * mouse_sensitivity) * (-1.0 if invert_y else 1.0)
	_mouse_delta = Vector2.ZERO
	if absf(yaw) > 0.0:
		_orbit = _orbit.rotated(_up, yaw)
	if absf(pitch_d) > 0.0:
		_orbit = _orbit.rotated(_orbit.x, -pitch_d)

	# 2.5) 翻滚回正弹簧(12.0 任务2):绕视线轴把屏幕上转向参考上的投影。
	# 角速度 = 角度成比例(增益 ROLL_DAMP_GAIN),封顶 roll_align_rate、下限 ROLL_MIN_RATE
	# (防指数拖尾,同 up 追重力的 7.0 结构);死区外 10° 线性淡入(消介入瞬间的角速度阶跃)。
	var view0 := -_orbit.z
	var pole_ang := acos(clampf(absf(view0.dot(_up)), 0.0, 1.0))   # 视线到最近极点的角距
	var dz := deg_to_rad(pole_deadzone_deg)
	if pole_ang > dz and roll_align_rate > 0.0:
		var upp := _up - view0 * _up.dot(view0)
		if upp.length_squared() > 1e-8:
			upp = upp.normalized()
			var cosr := clampf(_orbit.y.dot(upp), -1.0, 1.0)
			var roll := acos(cosr)
			if roll > deg_to_rad(0.02):
				var axis_sign := signf(_orbit.y.cross(upp).dot(view0))
				if axis_sign == 0.0:
					axis_sign = 1.0   # 恰 180° 倒挂:两个方向等价,任取
				var fade := clampf((pole_ang - dz) / deg_to_rad(10.0), 0.0, 1.0)
				var omega := clampf(ROLL_DAMP_GAIN * roll,
					deg_to_rad(ROLL_MIN_RATE), deg_to_rad(roll_align_rate))
				var step := minf(roll, omega * fade * dt)
				_orbit = _orbit.rotated(view0, axis_sign * step)
	_orbit = _orbit.orthonormalized()   # 累积旋转防数值漂移(每帧一次,廉价)

	# 3) 注入球的原始屏幕轴(12.0 任务4:相机不再预投影/无退化分支——极点回退由球侧
	# 用"视线投影为主、屏幕上投影兜底 + 混合带/滞回"处理,见 ball.gd 移动基段)
	_ball.cam_fwd = -_orbit.z     # 视线(完整三维,近极点时球侧回退)
	_ball.cam_right = _orbit.x    # 屏幕右(= 相机 basis.x,T1 镜像判据的权威轴)
	_ball.cam_up = _orbit.y       # 屏幕上

	# 4) 机位:焦点在球(略抬),相机沿 _orbit.z 后撤 distance;姿态=轨道基直接构造
	# (弃用 look_at)。球恒在视轴上。
	var focus := bp + _up * aim_up
	var d: Vector3 = _orbit.z
	var arm := distance
	var slide := false
	# 贴地滑行(12.0 收口:仅球有行驶面时生效,其他方向纯扫掠):吊臂末端低于
	# (行驶面+净高)→ 臂长截到视线与净高平面的交点——相机沿地面滑行,球仍在视轴上;
	# 视线越低交点越近,直逼近景硬下限(近景渐隐=任务3 补偿)。
	if _ball.grounded:
		var floor_h: float = (bp - _up * _ball_radius).dot(_up) + ground_clearance
		var s := d.dot(_up)
		if s < -1e-4 and focus.dot(_up) + s * arm < floor_h:
			arm = (floor_h - focus.dot(_up)) / s
			slide = true
	# 视线遮挡扫掠(排除球自身):真有几何挡时压短。
	# ⚠️ 12.0 收口:不再用 min_arm 硬顶扫掠结果——几何比 min_arm 更近时旧写法会把相机
	# 顶回几何里(贴墙+乱拖实测必穿模)。穿模优先级高于近景观感:扫掠说多短就多短,
	# "球糊满屏"由近景渐隐(任务3)补偿;min_arm 降级为渐隐窗口锚点。
	var target_len := clampf(_cast_boom(focus, d * arm), 0.0, arm)
	if _arm_len < 0.0 or jumped or target_len < _arm_len:
		_arm_len = target_len
	else:
		_arm_len = minf(_arm_len + recover_speed * dt, target_len)
	global_position = _pos
	_cam.global_transform = Transform3D(_orbit, focus + d * _arm_len)

	# 5) 近景球体渐隐(任务3):臂长进渐隐窗口→球透明化(前方几何可见),拉远恢复。
	# 一阶阻尼 0.2s 防臂长在窗口边界抖动引起的闪烁;恢复 5τ=1s 内回不透明(验收口径)。
	var alpha_target := lerpf(fade_alpha_min, 1.0,
		clampf((_arm_len - min_arm) / maxf(fade_span, 0.01), 0.0, 1.0))
	_ball_alpha += (alpha_target - _ball_alpha) * minf(1.0, dt / 0.2)
	var tr := 1.0 - _ball_alpha
	if tr < 0.005:
		tr = 0.0   # 贴零截断:完全不透明走不透明渲染管线(免半透明排序开销)
	for m in _ball_meshes:
		m.transparency = tr

	# 6) 扫掠断言日志(任务3,log_clearance 开时):双通道穿模检测,只记录不干预
	if log_clearance:
		clear_checks += 1
		var cp: Vector3 = _cam.global_position
		_clear_probe.radius = collide_margin - 0.02
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = _clear_probe
		q.transform = Transform3D(Basis(), cp)
		q.collision_mask = 1
		q.exclude = [_ball.get_rid()]
		if get_world_3d().direct_space_state.intersect_shape(q, 1).size() > 0:
			clear_violations += 1
		var rq := PhysicsRayQueryParameters3D.create(bp, cp, 1, [_ball.get_rid()])
		if get_world_3d().direct_space_state.intersect_ray(rq):
			ray_blocked += 1

## 球形扫掠焦点→机位,返回安全臂长(排除球自身,只在视线被几何挡时压短)
func _cast_boom(from: Vector3, boom: Vector3) -> float:
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = _probe
	params.transform = Transform3D(Basis(), from)
	params.motion = boom
	params.collision_mask = 1
	params.exclude = [_ball.get_rid()] if _ball else []
	var res := get_world_3d().direct_space_state.cast_motion(params)
	var frac: float = res[0] if res.size() > 0 else 1.0
	return boom.length() * frac

static func _perp(u: Vector3) -> Vector3:
	var a := Vector3.FORWARD if absf(u.z) < 0.9 else Vector3.RIGHT
	return u.cross(a).cross(u).normalized()
