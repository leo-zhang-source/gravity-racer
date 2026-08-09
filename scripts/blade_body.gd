extends AnimatableBody3D
## 改进计划13.0 任务2:圆缘叶片体。实体=(核心区×[±core_half])⊕球(rim_r)(见 tools/round_blades.py)。
## 鸭子接口与 fillet_arc/rounded_box 一致(ball.gd 的圆滑体通道,勿用 class_name——无头 -s 拿不到):
##   get_analytic_normal(world_pos):SDF 梯度 = normalize(p − clamp₃D(p, core));
##     面/侧壁/缘弧/角一个公式连续覆盖,多段线离散下靠"顶点扇"保持连续。
##   get_convex_radius(world_pos):核心正上/下(平面)=0,缘区=rim_r——
##     分速豁免 v_esc=√((g+A)(r+球r))×1.15,低速吸着卷缘、高速按凸棱铁律飞出(9.0/10.0 机制)。
## 数据由 skeleton_wave._build 注入(已含 model_scale)。

var rings: Array = []        # Array[PackedVector2Array] ∂core 各环(首环外圈 CCW,孔环 CW)
var rim_r := 1.25            # 圆缘半径(米,场景尺度)
var core_half := 2.25        # 核心半厚 = h − rim_r(米,场景尺度)


func get_analytic_normal(world_pos: Vector3) -> Vector3:
	var lp := global_transform.affine_inverse() * world_pos
	var p2 := Vector2(lp.x, lp.y)
	var q2 := p2 if _inside_core(p2) else _closest_on_rings(p2)
	var d := lp - Vector3(q2.x, q2.y, clampf(lp.z, -core_half, core_half))
	if d.length_squared() < 1e-10:
		return (global_transform.basis * Vector3(0, 0, signf(lp.z) if lp.z != 0.0 else 1.0)).normalized()
	return (global_transform.basis * d).normalized()


func get_convex_radius(world_pos: Vector3) -> float:
	var lp := global_transform.affine_inverse() * world_pos
	if absf(lp.z) <= core_half + 0.01 and _inside_core(Vector2(lp.x, lp.y)):
		return 0.0   # 侧壁中段/深部:视作平面(竖直侧壁无凸限)
	if _inside_core(Vector2(lp.x, lp.y)) and absf(lp.z) > core_half:
		return 0.0   # 平顶/平底正上方:平面
	return rim_r


func _closest_on_rings(p: Vector2) -> Vector2:
	var best := p
	var bd := INF
	for ring in rings:
		var pts := ring as PackedVector2Array
		var n := pts.size()
		for i in n:
			var a := pts[i]
			var ab := pts[(i + 1) % n] - a
			var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0)
			var q := a + ab * t
			var dd := p.distance_squared_to(q)
			if dd < bd:
				bd = dd
				best = q
	return best


func _inside_core(p: Vector2) -> bool:
	var cnt := 0
	for ring in rings:
		var pts := ring as PackedVector2Array
		var n := pts.size()
		for i in n:
			var a := pts[i]
			var b := pts[(i + 1) % n]
			if (a.y > p.y) != (b.y > p.y):
				if a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y) > p.x:
					cnt += 1
	return cnt % 2 == 1
