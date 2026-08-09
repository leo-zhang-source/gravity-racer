extends Node3D
## 循环空间(问题清单 #2/#3;修复计划5.0 距离渐显;修复计划6.0 六方向统一):
## 1) 按场地包围盒算世界单元,注入球(球在 _integrate_forces 里瞬移回绕);
## 2) 生成六方向视觉副本(无碰撞)——坠落/环顾瞄准的信息来源,瞬移隐形的前提。
##
## ⚠️ 包围盒必须从 CSG 节点定义解析计算(Box=size,Polygon=顶点×depth),
## 不能用 get_aabb():正常游戏启动时 CSG 网格未必烘焙完,拿到空 AABB 会让
## 世界单元退化成边距大小——回环边界切进场地(计数狂涨)、副本叠在原场地上
## (画面变"滑板公园")、天空无副本。2026-07-05 录屏的 #2/#3/#6 全是这一个根因。
##
## 修复计划6.0:三轴单元统一成一个 U(由 target_fall_time 反推),让"1.6U 全实/2.3U 全透/
## 第3层诞生在 3U"这套渐显配比对六个方向同时成立——水平闪现的根因是水平层数与渐显窗口
## 没对齐(旧 copy_layers_h=1 把水平副本全塞进 <D_near 的全实区,穿越即 100% 不透明弹出)。
## (旧注释"水平边距须<球径"已随 ball.gd 的 AFK 空柱救援上线而作废,删。)

@export var geometry_path: NodePath
@export var ball_path: NodePath
## 目标跨单元坠落时长(秒):U 的唯一来源(修复计划6.0)。>0 时据此反推坠落距离 U,
## 三轴单元统一 = U×U×U;3.0–4.0 是验收带,默认 3.0(U≈94.5m)。想改坠落时长只调这一个,
## 其余(单元/边距/渐显窗口/副本格)全自动跟随。≤0 时退回下面 unit_margin 的兼容路径。
@export var target_fall_time := 3.0
## 兼容回退项(修复计划6.0 退役):仅当 target_fall_time ≤ 0 时启用,单元 = 场地包围盒 + 此三元组
## (各轴可不同)。正常路径用统一 U,不读此值。
@export var unit_margin := Vector3(20.0, 8.0, 18.0)
@export var copies_enabled := true                 ## 视觉副本开关
## 副本距离渐显(修复计划5.0/6.0):把"隐没"从雾接管过来——按到相机距离给副本材质算不透明度,
## D_near(此×U)内全实、D_far(此×U)外全透、之间单调渐隐。新副本恒诞生在 D_far 外(全透明)故永不弹出。
## 按"单元 U 倍数"存,换 target_fall_time 自动缩放。六方向同一套(单元统一后对全轴生效)。
## ⚠️ fade_far_units 必须 < 3(最远层在 3U):否则最远层落在渐显窗口内、永不全透,远边缘会 pop。
@export var fade_near_units := 1.6                  ## 全不透明半径 = 此×U(默认 U≈94.5m ⇒ ≈151m)
@export var fade_far_units := 2.3                   ## 全透明半径 = 此×U(≈217m);须 < 3(最远层 3U 之内)
## 副本与本体逐面同色(顶点色烘焙),远层靠环境雾融入背景——这是瞬移无缝(球从本体
## 旁送到副本旁地面不跳色)+ 消除远层 pop 的前提(修复计划4.0)。

var unit_size := Vector3.ZERO   # 三轴单元尺寸(修复计划6.0 统一后 = U×U×U)
var wrap_U := 0.0               # 统一单元 U(渐显窗口/最远层的基准;某轴被场地顶大时仍用它算渐显)

func _ready() -> void:
	# 等一帧让所有节点进树、全局变换就绪(包围盒计算不依赖 CSG 烘焙)
	await get_tree().process_frame
	_setup()

func _setup() -> void:
	var geo := get_node(geometry_path) as Node3D
	var ball = get_node(ball_path)   # 动态类型:要写它的脚本属性
	var aabb := _merged_aabb(geo)
	if aabb.size.x < 4.0 or aabb.size.y < 0.5 or aabb.size.z < 4.0:
		push_error("WorldWrap:场地包围盒异常 %s——回环与副本已禁用,检查 Geometry 内容" % aabb)
		return
	# 修复计划6.0 · T1:三轴统一单元 U = target_fall_time 反推的跨单元坠落距离。
	# 各轴单元 = U;若某轴场地边长+2 > U(未来场地变大),该轴以场地边长+2 兜底并告警(单元非均匀)。
	if target_fall_time > 0.0:
		wrap_U = _fall_height(target_fall_time, ball.g_strength, ball.terminal_speed)
		unit_size = Vector3(
			maxf(wrap_U, aabb.size.x + 2.0),
			maxf(wrap_U, aabb.size.y + 2.0),
			maxf(wrap_U, aabb.size.z + 2.0))
		for ax in 3:
			if unit_size[ax] > wrap_U + 0.01:
				push_warning("WorldWrap:%s 轴场地过大,单元非均匀(%.1f>U %.1f)——增大 target_fall_time 或缩场地"
					% [["X", "Y", "Z"][ax], unit_size[ax], wrap_U])
	else:
		# 兼容回退(target_fall_time ≤ 0):旧的 场地+unit_margin 三元组,各轴可不同
		unit_size = aabb.size + unit_margin
		wrap_U = unit_size.y
	ball.wrap_center = aabb.get_center()
	ball.wrap_half = unit_size * 0.5
	ball.rescue_center = ball.wrap_center   # 空柱救援(T4)的漂移目标 = 场地中心
	var uniform: bool = is_equal_approx(unit_size.x, unit_size.y) and is_equal_approx(unit_size.x, unit_size.z)
	print("WorldWrap:场地=%s 单元=%s(U≈%.1f,三轴%s) 跨单元坠落≈%.1fs"
		% [aabb.size.snappedf(0.1), unit_size.snappedf(0.1), wrap_U,
		"统一" if uniform else "非均匀!", _fall_time(unit_size.y, ball.g_strength, ball.terminal_speed)])
	if copies_enabled:
		# 副本 mesh 靠 CSG.bake_static_mesh(),需等 CSG 求值完(启动早期返回空);
		# wrap 注入已在上面完成、不依赖它,副本晚几帧出现无碍
		for i in 8:
			await get_tree().process_frame
		_spawn_copies(geo)

## 自由落体距离(重力 g、终速 term):加速段抛物线,到终速后匀速
func _fall_height(t: float, g: float, term: float) -> float:
	var t_term := term / g
	if t <= t_term:
		return 0.5 * g * t * t
	return 0.5 * g * t_term * t_term + term * (t - t_term)

## _fall_height 的反函数(给定坠落距离求时长,仅日志用)
func _fall_time(h: float, g: float, term: float) -> float:
	var t_term := term / g
	var h_term := 0.5 * g * t_term * t_term
	if h <= h_term:
		return sqrt(2.0 * h / g)
	return t_term + (h - h_term) / term

## 从节点定义解析包围盒(确定性,不等烘焙);未知类型回退 get_aabb()。
## 改进计划10.0·任务2:生成器件(节点组 "rounded_geo",RoundedBox 等)AABB 从 size 参数直算——
## world_wrap 原本只认 CSGShape3D,生成器件不扩这里回环单元直接失效(规则0点名的隐形雷)。
func _merged_aabb(geo: Node3D) -> AABB:
	var result := AABB()
	var first := true
	for node in get_tree().get_nodes_in_group("rounded_geo"):
		if not geo.is_ancestor_of(node):
			continue
		var sz: Vector3 = node.size
		var b: AABB = (node as Node3D).global_transform * AABB(-sz * 0.5, sz)
		result = b if first else result.merge(b)
		first = false
	for node in geo.find_children("*", "CSGShape3D", true, false):
		var local: AABB
		if node is CSGBox3D:
			local = AABB(-(node as CSGBox3D).size * 0.5, (node as CSGBox3D).size)
		elif node is CSGPolygon3D:
			var poly := node as CSGPolygon3D
			if poly.polygon.is_empty():
				continue
			var mn := Vector2(INF, INF)
			var mx := Vector2(-INF, -INF)
			for p in poly.polygon:
				mn = mn.min(p)
				mx = mx.max(p)
			# MODE_DEPTH 沿本地 −Z 挤出:局部盒 z∈[−depth,0](与 build_playground 摆放约定配对,
			# 改任何一处极性必须两处同改,否则单元会朝挤出反方向多算 depth 米)
			local = AABB(Vector3(mn.x, mn.y, -poly.depth), Vector3(mx.x - mn.x, mx.y - mn.y, poly.depth))
		else:
			local = (node as GeometryInstance3D).get_aabb()
			if local.size.length_squared() < 1e-6:
				push_warning("WorldWrap:%s 包围盒为空(未烘焙?),已跳过" % node.name)
				continue
		var b: AABB = (node as Node3D).global_transform * local
		result = b if first else result.merge(b)
		first = false
	return result

func _spawn_copies(geo: Node3D) -> void:
	# T1:副本用烘焙合并 Mesh 的实例(MeshInstance3D 共享同一 mesh 资源),不再 duplicate
	# 整棵 CSG 树——CSG 实时求值极贵,层数一加节点数/帧耗爆炸。烘焙后加层才加得起。
	# ⚠️ 副本必须与本体视觉完全一致(顶点色 = 本体各面色),否则瞬移把球从本体旁送到
	# 副本旁时地面颜色跳变=穿帮(修复计划4.0 codex 发现的"白色平台突现")。
	var mesh := _bake_combined_mesh(geo)
	if mesh == null:
		push_warning("WorldWrap:副本 mesh 烘焙为空,跳过副本(CSG 未烘焙完?)")
		return
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true   # 显示烘焙进 mesh 的本体各面色
	mat.roughness = 1.0
	# 修复计划5.0/6.0 · 副本距离渐显(把"隐没"从雾接管过来,终结六方向"突然出现")。
	# 用内建 distance fade 的 Pixel Dither 模式——抖动+discard 走不透明通道,不进半透明排序,
	# 从根上避免多副本互相排序错乱闪烁。Godot 语义:min<max=近隐远显;min>max 时反转成
	# "近显远隐"(正是所需),故 min=D_far(远处全透)、max=D_near(近处全实)。距离取视空间
	# 深度,单一共享材质对所有副本逐像素各按自身距离生效。基准用统一 U(六方向等价)。
	var d_near := fade_near_units * wrap_U
	var d_far := fade_far_units * wrap_U
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
	mat.distance_fade_min_distance = d_far
	mat.distance_fade_max_distance = d_near
	var cells := _copy_cells()
	var farthest := 3.0 * wrap_U   # 最远层=六向第3层板,诞生距离 3U(须 > D_far 才在全透明区出生)
	print("WorldWrap:副本距离渐显 D_near=%.0fm(%.1f×U) D_far=%.0fm(%.1f×U);最远层≈%.0fm(3U) %s D_far;副本 %d 格"
		% [d_near, fade_near_units, d_far, fade_far_units, farthest,
		">" if farthest > d_far else "≤(!渐显窗口塞不满)", cells.size()])
	for cell in cells:
		var mi := MeshInstance3D.new()
		mi.name = "Copy_%+d%+d%+d" % [int(cell.x), int(cell.y), int(cell.z)]
		mi.mesh = mesh                                   # 共享同一 mesh 资源
		mi.position = geo.global_position + cell * unit_size
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = mat                        # 所有副本同一材质=与本体一致
		add_child(mi)

## 副本单元格集合(修复计划6.0:六方向统一)。切比雪夫半径 ≤2 全铺(5×5×5−中心=124 格)——
## 任意方向(含 XZ 对角)近场无洞;再沿六个轴向各补一块半径3的 3×3 板(54 格)——让每个方向
## 的最远副本诞生在 3U(>D_far)、在全透明区出生,渐显窗口 [D_near,D_far] 恒有内容平滑显形。
## 共 178 格(共享同一烘焙 mesh 的静态实例,<200 预算)。⚠️ 六向对称是"所有方向观感一致"的前提。
## 性能兜底(F5 帧率不足才动,按序砍,绝不砍第3层轴向板=防 pop 底线):
##   ①先砍半径2的竖直斜格 |dy|=2(坠落已由 ±Y 轴向板覆盖);②再把半径2收成"XZ 平面环+竖直板"。
func _copy_cells() -> Array:
	var cells := []
	# 切比雪夫半径 ≤2 全铺(5×5×5 除中心 = 124 格)
	for dx in [-2, -1, 0, 1, 2]:
		for dy in [-2, -1, 0, 1, 2]:
			for dz in [-2, -1, 0, 1, 2]:
				if dx != 0 or dy != 0 or dz != 0:
					cells.append(Vector3(dx, dy, dz))
	# 六向第3层 3×3 板(半径3,垂直该轴的 ±1 面):±X/±Y/±Z 各一块,共 54 格
	for s in [-3, 3]:
		for a in [-1, 0, 1]:
			for b in [-1, 0, 1]:
				cells.append(Vector3(s, a, b))   # ±X 板
				cells.append(Vector3(a, s, b))   # ±Y 板
				cells.append(Vector3(a, b, s))   # ±Z 板
	return cells

## 把 Geometry 下所有几何(CSG 烘焙 + 生成器件)合并成一份 ArrayMesh(相对 geo 局部坐标),
## 顶点色 = 各件材质 albedo(让副本与本体逐面同色)。
## 改进计划10.0·任务2:生成器件(组 "rounded_geo")mesh 直接并入烘焙——不扩这里副本缺件。
func _bake_combined_mesh(geo: Node3D) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var geo_inv := geo.global_transform.affine_inverse()
	var any := false
	for csg in geo.find_children("*", "CSGShape3D", true, false):
		var baked: ArrayMesh = (csg as CSGShape3D).bake_static_mesh()
		if baked == null or baked.get_surface_count() == 0:
			continue
		var col := Color(0.6, 0.6, 0.6)
		var csg_mat = (csg as CSGShape3D).material
		if csg_mat is StandardMaterial3D:
			col = (csg_mat as StandardMaterial3D).albedo_color
		if _append_surfaces(st, baked, geo_inv * (csg as Node3D).global_transform, col):
			any = true
	for node in get_tree().get_nodes_in_group("rounded_geo"):
		if not geo.is_ancestor_of(node):
			continue
		var mi := (node as Node3D).get_node_or_null("Mesh") as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if _append_surfaces(st, mi.mesh, geo_inv * (node as Node3D).global_transform, node.albedo):
			any = true
	return st.commit() if any else null

## 追加一份 mesh 的全部表面(带变换与顶点色)——CSG 与生成器件共用
func _append_surfaces(st: SurfaceTool, mesh: Mesh, xform: Transform3D, col: Color) -> bool:
	var did := false
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var norms = arr[Mesh.ARRAY_NORMAL]   # 可能为 null(弱类型判空)
		var idx = arr[Mesh.ARRAY_INDEX]      # 可能为 null
		var has_n: bool = norms != null and norms.size() == verts.size()
		if idx != null and idx.size() > 0:
			for ii in idx:
				st.set_color(col)
				if has_n:
					st.set_normal((xform.basis * norms[ii]).normalized())
				st.add_vertex(xform * verts[ii])
		else:
			for vi in verts.size():
				st.set_color(col)
				if has_n:
					st.set_normal((xform.basis * norms[vi]).normalized())
				st.add_vertex(xform * verts[vi])
		did = true
	return did
