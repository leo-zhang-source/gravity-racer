extends CanvasLayer
## 调试 HUD:速度、当前重力方向、离面计时(坠落计时器)、上次坠落时长、回环次数。
## 对应《Demo计划》W5"坠落计时器(屏幕显示离面秒数)"与 §5 测试流程的记录项。

@export var ball_path: NodePath

@onready var _label: Label = $Label
var _ball   # 球节点(动态类型)

func _ready() -> void:
	_ball = get_node_or_null(ball_path)

func _process(_dt: float) -> void:
	if _ball == null:
		return
	var state: String = "地面" if _ball.grounded else "离面 %.1f s" % _ball.airborne_time
	if _ball.rescue_active:
		state += "  [空柱救援]"
	var unit: String = "回环未启用!" if _ball.wrap_half.x == INF \
		else "单元 %.0f×%.0f×%.0f" % [_ball.wrap_half.x * 2, _ball.wrap_half.y * 2, _ball.wrap_half.z * 2]
	# 磁吸仪表(8.0 任务1 + 9.0 任务1):接触=A段;脚下=沿重力近场;侧=星型最近侧向候选
	# (方向+面距,"←吸"=本帧正被该侧向目标施力)
	var side: String = "—"
	if _ball.mag_probe_dist >= 0.0:
		side = "[%s] %.2f m%s" % [_axis_name(_ball.mag_probe_dir), _ball.mag_probe_dist,
			"  ←吸" if _ball.mag_target_side else ""]
	var mag: String = "吸附  接触 %s    脚下 %s    侧 %s" % [
		("√ %.1f" % _ball.mag_contact_accel) if _ball.mag_contact_on else "×",
		("%.2f m" % _ball.mag_field_dist) if _ball.mag_field_dist >= 0.0 else "—",
		side]
	_label.text = "\n".join([
		"速度  %5.1f m/s" % _ball.speed,
		"重力  %s   %s" % [_axis_name(_ball.gravity_dir), state],
		"上次坠落 %.1f s    回环 ×%d    %s" % [_ball.last_fall_time, _ball.wrap_count, unit],
		mag,
		"",
		"鼠标 转视角   WASD 相对移动(反向=减速)   R 复位   ESC 释放鼠标",
	])

static func _axis_name(d: Vector3) -> String:
	var ax := d.abs().max_axis_index()
	return ("+" if d[ax] > 0.0 else "-") + ["X", "Y", "Z"][ax]
