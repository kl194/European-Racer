extends Path3D
class_name TrackGenerator
## Procedural closed-loop track generator built from Path3D (Curve3D).
## Generates asphalt road with procedural lane markings, shoulders, embankment,
## metal guardrails with collision, start/finish gate, sector checkpoints,
## and low-poly Carpathian hills + coniferous trees.

signal start_finish_crossed(body: Node3D)
signal checkpoint_crossed(index: int, body: Node3D)

@export_group("Road Dimensions")
@export var road_width: float = 10.0
@export var shoulder_width: float = 2.4
@export var shoulder_drop: float = 0.25
@export var skirt_width: float = 6.5
@export var skirt_drop: float = 8.0
@export var sample_spacing: float = 4.0

@export_group("Guardrails")
@export var guardrail_height: float = 0.85
@export var guardrail_thickness: float = 0.22
@export var guardrail_offset: float = 0.9
@export var post_interval: int = 2

@export_group("Environment")
@export var tree_count: int = 260
@export var tree_min_distance_from_road: float = 10.5
@export var terrain_radius: float = 280.0
@export var random_seed: int = 1987 # ZAZ Tavria birth year

var _generated_root: Node3D
var _sample_points: Array[Vector3] = []
var _sample_forwards: Array[Vector3] = []
var _sample_rights: Array[Vector3] = []
var _sample_distances: Array[float] = []
var _total_length: float = 0.0


func _ready() -> void:
	if curve == null or curve.point_count < 3:
		_create_default_carpathian_curve()
	generate_track()


func generate_track() -> void:
	if _generated_root != null:
		_generated_root.queue_free()
		_generated_root = null

	_generated_root = Node3D.new()
	_generated_root.name = "GeneratedTrack"
	add_child(_generated_root)

	_bake_samples()
	if _sample_points.size() < 4:
		push_warning("TrackGenerator: curve has too few samples.")
		return

	_build_road_mesh_and_collision()
	_build_shoulders_and_embankment()
	_build_guardrails()
	_build_start_finish_gate()
	_build_checkpoints()
	_build_carpathian_hills()
	_build_coniferous_trees()


func get_spawn_transform() -> Transform3D:
	if _sample_points.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3(0.0, 1.2, 0.0))

	# VehicleBody3D faces local +Z. Build basis so +Z points along road forward.
	var forward: Vector3 = _sample_forwards[0].normalized()
	var up: Vector3 = Vector3.UP
	var right: Vector3 = up.cross(forward).normalized()
	up = forward.cross(right).normalized()
	var basis := Basis(right, up, forward)
	var pos: Vector3 = _sample_points[0] + Vector3.UP * 0.95
	return Transform3D(basis, pos)


func _create_default_carpathian_curve() -> void:
	curve = Curve3D.new()
	# Closed serpentine mountain loop (~850m) with sweeping curves and gentle elevation.
	var pts: Array[Vector3] = [
		Vector3(0, 0, 0),
		Vector3(0, 1, 55),
		Vector3(18, 4, 110),
		Vector3(62, 8, 138),
		Vector3(115, 11, 120),
		Vector3(138, 14, 72),
		Vector3(106, 16, 26),
		Vector3(78, 15, -18),
		Vector3(118, 12, -68),
		Vector3(130, 8, -124),
		Vector3(82, 4, -158),
		Vector3(24, 1, -138),
		Vector3(-18, -1, -92),
		Vector3(-6, -1, -46),
	]
	for p in pts:
		curve.add_point(p)
	curve.bake_interval = 1.5
	_smooth_curve_handles()


func _smooth_curve_handles() -> void:
	var count: int = curve.point_count
	for i in range(count):
		var prev_p: Vector3 = curve.get_point_position((i - 1 + count) % count)
		var curr_p: Vector3 = curve.get_point_position(i)
		var next_p: Vector3 = curve.get_point_position((i + 1) % count)
		var tangent: Vector3 = (next_p - prev_p).normalized()
		var handle_len: float = minf(curr_p.distance_to(prev_p), curr_p.distance_to(next_p)) * 0.34
		curve.set_point_in(i, -tangent * handle_len)
		curve.set_point_out(i, tangent * handle_len)


func _bake_samples() -> void:
	_sample_points.clear()
	_sample_forwards.clear()
	_sample_rights.clear()
	_sample_distances.clear()

	# Append a temporary closing segment if last point isn't near first point.
	var closed_curve: Curve3D = curve.duplicate()
	var first_p: Vector3 = closed_curve.get_point_position(0)
	var last_p: Vector3 = closed_curve.get_point_position(closed_curve.point_count - 1)
	if first_p.distance_to(last_p) > 0.5:
		closed_curve.add_point(first_p, closed_curve.get_point_in(0), closed_curve.get_point_out(0))

	_total_length = closed_curve.get_baked_length()
	var count: int = maxi(16, int(ceil(_total_length / sample_spacing)))
	var step: float = _total_length / float(count)

	for i in range(count):
		var d: float = float(i) * step
		var p: Vector3 = closed_curve.sample_baked(d, true)
		_sample_points.append(p)
		_sample_distances.append(d)

	for i in range(count):
		var prev_p: Vector3 = _sample_points[(i - 1 + count) % count]
		var next_p: Vector3 = _sample_points[(i + 1) % count]
		var fwd: Vector3 = (next_p - prev_p)
		fwd.y *= 0.65
		fwd = fwd.normalized()
		var right: Vector3 = Vector3.UP.cross(fwd).normalized()
		_sample_forwards.append(fwd)
		_sample_rights.append(right)


func _build_road_mesh_and_collision() -> void:
	var n: int = _sample_points.size()
	var half_w: float = road_width * 0.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var collision_faces := PackedVector3Array()

	for i in range(n):
		var j: int = (i + 1) % n
		var p0: Vector3 = _sample_points[i] - _sample_rights[i] * half_w
		var p1: Vector3 = _sample_points[i] + _sample_rights[i] * half_w
		var p2: Vector3 = _sample_points[j] - _sample_rights[j] * half_w
		var p3: Vector3 = _sample_points[j] + _sample_rights[j] * half_w

		var v0: float = _sample_distances[i] * 0.12
		var v1: float = (_total_length if j == 0 else _sample_distances[j]) * 0.12

		_add_quad(st, p0, p1, p2, p3, Vector2(0.0, v0), Vector2(1.0, v0), Vector2(0.0, v1), Vector2(1.0, v1))

		collision_faces.append(p0)
		collision_faces.append(p2)
		collision_faces.append(p1)
		collision_faces.append(p1)
		collision_faces.append(p2)
		collision_faces.append(p3)

	st.generate_normals()
	var mesh: ArrayMesh = st.commit()

	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_texture = _create_asphalt_texture()
	road_mat.roughness = 0.88
	road_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = "RoadMesh"
	mesh_inst.mesh = mesh
	mesh_inst.material_override = road_mat
	_generated_root.add_child(mesh_inst)

	var static_body := StaticBody3D.new()
	static_body.name = "RoadCollision"
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(collision_faces)
	shape.backface_collision = true
	var col_shape := CollisionShape3D.new()
	col_shape.shape = shape
	static_body.add_child(col_shape)
	_generated_root.add_child(static_body)


func _build_shoulders_and_embankment() -> void:
	var n: int = _sample_points.size()
	var half_w: float = road_width * 0.5
	var st_shoulder := SurfaceTool.new()
	st_shoulder.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_skirt := SurfaceTool.new()
	st_skirt.begin(Mesh.PRIMITIVE_TRIANGLES)
	var shoulder_faces := PackedVector3Array()

	for i in range(n):
		var j: int = (i + 1) % n
		var v0: float = _sample_distances[i] * 0.1
		var v1: float = (_total_length if j == 0 else _sample_distances[j]) * 0.1

		for side in [-1.0, 1.0]:
			var inner_i: Vector3 = _sample_points[i] + _sample_rights[i] * (half_w * side)
			var outer_i: Vector3 = _sample_points[i] + _sample_rights[i] * ((half_w + shoulder_width) * side) + Vector3.DOWN * shoulder_drop
			var inner_j: Vector3 = _sample_points[j] + _sample_rights[j] * (half_w * side)
			var outer_j: Vector3 = _sample_points[j] + _sample_rights[j] * ((half_w + shoulder_width) * side) + Vector3.DOWN * shoulder_drop

			if side > 0.0:
				_add_quad(st_shoulder, inner_i, outer_i, inner_j, outer_j, Vector2(0, v0), Vector2(1, v0), Vector2(0, v1), Vector2(1, v1))
			else:
				_add_quad(st_shoulder, outer_i, inner_i, outer_j, inner_j, Vector2(0, v0), Vector2(1, v0), Vector2(0, v1), Vector2(1, v1))

			shoulder_faces.append(inner_i)
			shoulder_faces.append(inner_j)
			shoulder_faces.append(outer_i)
			shoulder_faces.append(outer_i)
			shoulder_faces.append(inner_j)
			shoulder_faces.append(outer_j)

			var skirt_i: Vector3 = outer_i + _sample_rights[i] * (skirt_width * side) + Vector3.DOWN * skirt_drop
			var skirt_j: Vector3 = outer_j + _sample_rights[j] * (skirt_width * side) + Vector3.DOWN * skirt_drop
			if side > 0.0:
				_add_quad(st_skirt, outer_i, skirt_i, outer_j, skirt_j, Vector2(0, v0), Vector2(1, v0), Vector2(0, v1), Vector2(1, v1))
			else:
				_add_quad(st_skirt, skirt_i, outer_i, skirt_j, outer_j, Vector2(0, v0), Vector2(1, v0), Vector2(0, v1), Vector2(1, v1))

	st_shoulder.generate_normals()
	var shoulder_mat := StandardMaterial3D.new()
	shoulder_mat.albedo_color = Color(0.39, 0.35, 0.29) # Carpathian gravel shoulder
	shoulder_mat.roughness = 0.96
	shoulder_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var shoulder_inst := MeshInstance3D.new()
	shoulder_inst.name = "Shoulders"
	shoulder_inst.mesh = st_shoulder.commit()
	shoulder_inst.material_override = shoulder_mat
	_generated_root.add_child(shoulder_inst)

	var shoulder_body := StaticBody3D.new()
	shoulder_body.name = "ShoulderCollision"
	var sh_shape := ConcavePolygonShape3D.new()
	sh_shape.set_faces(shoulder_faces)
	sh_shape.backface_collision = true
	var sh_col := CollisionShape3D.new()
	sh_col.shape = sh_shape
	shoulder_body.add_child(sh_col)
	_generated_root.add_child(shoulder_body)

	st_skirt.generate_normals()
	var skirt_mat := StandardMaterial3D.new()
	skirt_mat.albedo_color = Color(0.22, 0.31, 0.17) # Grassy slope embankment
	skirt_mat.roughness = 0.98
	skirt_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var skirt_inst := MeshInstance3D.new()
	skirt_inst.name = "Embankment"
	skirt_inst.mesh = st_skirt.commit()
	skirt_inst.material_override = skirt_mat
	_generated_root.add_child(skirt_inst)


func _build_guardrails() -> void:
	var n: int = _sample_points.size()
	var edge_dist: float = road_width * 0.5 + guardrail_offset

	var rail_st := SurfaceTool.new()
	rail_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rail_faces := PackedVector3Array()

	var rail_mat := StandardMaterial3D.new()
	rail_mat.albedo_color = Color(0.74, 0.76, 0.78)
	rail_mat.metallic = 0.55
	rail_mat.roughness = 0.45
	rail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.32, 0.34, 0.36)
	post_mat.metallic = 0.4
	post_mat.roughness = 0.6

	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.14, guardrail_height + 0.12, 0.14)

	var post_transforms: Array[Transform3D] = []

	for i in range(n):
		var j: int = (i + 1) % n
		for side in [-1.0, 1.0]:
			var base_i: Vector3 = _sample_points[i] + _sample_rights[i] * (edge_dist * side)
			var base_j: Vector3 = _sample_points[j] + _sample_rights[j] * (edge_dist * side)
			var bot_i: Vector3 = base_i + Vector3.UP * 0.40
			var top_i: Vector3 = base_i + Vector3.UP * guardrail_height
			var bot_j: Vector3 = base_j + Vector3.UP * 0.40
			var top_j: Vector3 = base_j + Vector3.UP * guardrail_height

			# Inner beam face
			_add_quad(rail_st, bot_i, top_i, bot_j, top_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
			# Top cap strip for low-poly thickness feel
			var out_i: Vector3 = _sample_rights[i] * (guardrail_thickness * side)
			var out_j: Vector3 = _sample_rights[j] * (guardrail_thickness * side)
			_add_quad(rail_st, top_i, top_i + out_i, top_j, top_j + out_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))

			# Collision wall (tall enough to keep cars from hopping over on bumps)
			var col_bot_i: Vector3 = base_i + Vector3.DOWN * 0.3
			var col_top_i: Vector3 = base_i + Vector3.UP * 1.4
			var col_bot_j: Vector3 = base_j + Vector3.DOWN * 0.3
			var col_top_j: Vector3 = base_j + Vector3.UP * 1.4
			rail_faces.append(col_bot_i)
			rail_faces.append(col_bot_j)
			rail_faces.append(col_top_i)
			rail_faces.append(col_top_i)
			rail_faces.append(col_bot_j)
			rail_faces.append(col_top_j)

			if i % post_interval == 0:
				var p_pos: Vector3 = base_i + Vector3.UP * (guardrail_height * 0.45) + out_i * 0.7
				var basis := Basis(_sample_rights[i], Vector3.UP, _sample_forwards[i])
				post_transforms.append(Transform3D(basis, p_pos))

	rail_st.generate_normals()
	var rail_inst := MeshInstance3D.new()
	rail_inst.name = "Guardrails"
	rail_inst.mesh = rail_st.commit()
	rail_inst.material_override = rail_mat
	_generated_root.add_child(rail_inst)

	var rail_body := StaticBody3D.new()
	rail_body.name = "GuardrailCollision"
	var rail_shape := ConcavePolygonShape3D.new()
	rail_shape.set_faces(rail_faces)
	rail_shape.backface_collision = true
	var rail_col := CollisionShape3D.new()
	rail_col.shape = rail_shape
	rail_body.add_child(rail_col)
	_generated_root.add_child(rail_body)

	# Posts rendered cleanly via MultiMeshInstance3D.
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = post_mesh
	mm.instance_count = post_transforms.size()
	for k in range(post_transforms.size()):
		mm.set_instance_transform(k, post_transforms[k])
	var posts_inst := MultiMeshInstance3D.new()
	posts_inst.name = "GuardrailPosts"
	posts_inst.multimesh = mm
	posts_inst.material_override = post_mat
	_generated_root.add_child(posts_inst)


func _build_start_finish_gate() -> void:
	var gate := Node3D.new()
	gate.name = "StartFinishGate"
	var fwd: Vector3 = _sample_forwards[0]
	var right: Vector3 = _sample_rights[0]
	var basis := Basis(right, Vector3.UP, fwd)
	gate.transform = Transform3D(basis, _sample_points[0])
	_generated_root.add_child(gate)

	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.86, 0.86, 0.84)
	pillar_mat.roughness = 0.5

	var banner_mat := StandardMaterial3D.new()
	banner_mat.albedo_texture = _create_checker_texture()
	banner_mat.roughness = 0.6

	var half_span: float = road_width * 0.5 + 0.75
	for side in [-1.0, 1.0]:
		var p_mesh := BoxMesh.new()
		p_mesh.size = Vector3(0.5, 5.2, 0.5)
		var p_inst := MeshInstance3D.new()
		p_inst.mesh = p_mesh
		p_inst.position = Vector3(half_span * side, 2.6, 0.0)
		p_inst.material_override = pillar_mat
		gate.add_child(p_inst)

	var b_mesh := BoxMesh.new()
	b_mesh.size = Vector3(half_span * 2.0 + 0.6, 1.1, 0.45)
	var b_inst := MeshInstance3D.new()
	b_inst.mesh = b_mesh
	b_inst.position = Vector3(0.0, 4.9, 0.0)
	b_inst.material_override = banner_mat
	gate.add_child(b_inst)

	# Paint a crisp checkered start line on the road surface slightly ahead of spawn.
	var line_mesh := BoxMesh.new()
	line_mesh.size = Vector3(road_width - 0.6, 0.03, 1.4)
	var line_inst := MeshInstance3D.new()
	line_inst.mesh = line_mesh
	line_inst.position = Vector3(0.0, 0.02, 2.2)
	line_inst.material_override = banner_mat
	gate.add_child(line_inst)

	var area := Area3D.new()
	area.name = "StartFinishArea"
	area.position = Vector3(0.0, 1.6, 2.2)
	var box := BoxShape3D.new()
	box.size = Vector3(road_width + 2.0, 4.0, 2.5)
	var col := CollisionShape3D.new()
	col.shape = box
	area.add_child(col)
	area.body_entered.connect(func(body: Node3D) -> void:
		start_finish_crossed.emit(body)
	)
	gate.add_child(area)


func _build_checkpoints() -> void:
	var n: int = _sample_points.size()
	var ratios: Array[float] = [0.33, 0.66]
	for idx in range(ratios.size()):
		var s_idx: int = int(floor(ratios[idx] * float(n))) % n
		var area := Area3D.new()
		area.name = "Checkpoint_%d" % idx
		var basis := Basis(_sample_rights[s_idx], Vector3.UP, _sample_forwards[s_idx])
		area.transform = Transform3D(basis, _sample_points[s_idx] + Vector3.UP * 1.6)
		var box := BoxShape3D.new()
		box.size = Vector3(road_width + 4.0, 4.5, 4.0)
		var col := CollisionShape3D.new()
		col.shape = box
		area.add_child(col)
		var cp_index: int = idx
		area.body_entered.connect(func(body: Node3D) -> void:
			checkpoint_crossed.emit(cp_index, body)
		)
		_generated_root.add_child(area)


func _build_carpathian_hills() -> void:
	var grid_size: int = 34
	var step: float = (terrain_radius * 2.0) / float(grid_size)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var heights: Array = []
	for gz in range(grid_size + 1):
		var row: Array = []
		for gx in range(grid_size + 1):
			var wx: float = -terrain_radius + float(gx) * step
			var wz: float = -terrain_radius + float(gz) * step
			var wy: float = _sample_hill_height(wx, wz)
			row.append(Vector3(wx, wy, wz))
		heights.append(row)

	for gz in range(grid_size):
		for gx in range(grid_size):
			var p0: Vector3 = heights[gz][gx]
			var p1: Vector3 = heights[gz][gx + 1]
			var p2: Vector3 = heights[gz + 1][gx]
			var p3: Vector3 = heights[gz + 1][gx + 1]
			_add_quad(st, p0, p1, p2, p3, Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1))

	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.20, 0.30, 0.16) # Deep Carpathian green
	mat.roughness = 0.98
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var inst := MeshInstance3D.new()
	inst.name = "CarpathianHills"
	inst.mesh = st.commit()
	inst.material_override = mat
	_generated_root.add_child(inst)


func _sample_hill_height(wx: float, wz: float) -> float:
	# Keep the central track valley lower than the road, rising into scenic ridges around the perimeter.
	var dist_from_center: float = Vector2(wx, wz).length()
	var base: float = -5.5
	var ridge_factor: float = clampf((dist_from_center - 145.0) / 110.0, 0.0, 1.0)
	var rolling: float = sin(wx * 0.018) * cos(wz * 0.021) * 14.0 + sin((wx + wz) * 0.012) * 11.0
	var mountains: float = ridge_factor * ridge_factor * (38.0 + absf(sin(wx * 0.015 - wz * 0.013)) * 28.0)
	var h: float = base + rolling * (0.25 + ridge_factor * 0.75) + mountains
	# Ensure hills never poke through the asphalt road.
	for i in range(0, _sample_points.size(), 2):
		var sp: Vector3 = _sample_points[i]
		var d_sq: float = (wx - sp.x) * (wx - sp.x) + (wz - sp.z) * (wz - sp.z)
		if d_sq < 900.0:
			h = minf(h, sp.y - 4.2)
	return h


func _build_coniferous_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed

	var trunk_transforms: Array[Transform3D] = []
	var foliage_low_transforms: Array[Transform3D] = []
	var foliage_mid_transforms: Array[Transform3D] = []
	var foliage_top_transforms: Array[Transform3D] = []

	var attempts: int = 0
	var min_d_sq: float = tree_min_distance_from_road * tree_min_distance_from_road

	while trunk_transforms.size() < tree_count and attempts < tree_count * 12:
		attempts += 1
		var angle: float = rng.randf_range(0.0, TAU)
		var radius: float = rng.randf_range(16.0, terrain_radius * 0.88)
		var tx: float = cos(angle) * radius
		var tz: float = sin(angle) * radius

		var too_close: bool = false
		for sp in _sample_points:
			var dx: float = tx - sp.x
			var dz: float = tz - sp.z
			if dx * dx + dz * dz < min_d_sq:
				too_close = true
				break
		if too_close:
			continue

		var ty: float = _sample_hill_height(tx, tz) - 0.3
		var s: float = rng.randf_range(0.85, 1.85)
		var yaw: float = rng.randf_range(0.0, TAU)
		var b := Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s))

		trunk_transforms.append(Transform3D(b, Vector3(tx, ty + 1.4 * s, tz)))
		foliage_low_transforms.append(Transform3D(b, Vector3(tx, ty + 3.2 * s, tz)))
		foliage_mid_transforms.append(Transform3D(b, Vector3(tx, ty + 4.9 * s, tz)))
		foliage_top_transforms.append(Transform3D(b, Vector3(tx, ty + 6.4 * s, tz)))

	if trunk_transforms.is_empty():
		return

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.24
	trunk_mesh.bottom_radius = 0.36
	trunk_mesh.height = 2.8
	trunk_mesh.radial_segments = 6

	var cone_low := CylinderMesh.new()
	cone_low.top_radius = 0.0
	cone_low.bottom_radius = 2.05
	cone_low.height = 3.2
	cone_low.radial_segments = 7

	var cone_mid := CylinderMesh.new()
	cone_mid.top_radius = 0.0
	cone_mid.bottom_radius = 1.55
	cone_mid.height = 2.8
	cone_mid.radial_segments = 7

	var cone_top := CylinderMesh.new()
	cone_top.top_radius = 0.0
	cone_top.bottom_radius = 1.05
	cone_top.height = 2.3
	cone_top.radial_segments = 7

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.28, 0.20, 0.14)
	trunk_mat.roughness = 0.95

	var pine_mat_dark := StandardMaterial3D.new()
	pine_mat_dark.albedo_color = Color(0.11, 0.23, 0.14)
	pine_mat_dark.roughness = 0.92

	var pine_mat_mid := StandardMaterial3D.new()
	pine_mat_mid.albedo_color = Color(0.14, 0.29, 0.16)
	pine_mat_mid.roughness = 0.90

	_add_multimesh("TreeTrunks", trunk_mesh, trunk_mat, trunk_transforms)
	_add_multimesh("TreeFoliageLow", cone_low, pine_mat_dark, foliage_low_transforms)
	_add_multimesh("TreeFoliageMid", cone_mid, pine_mat_mid, foliage_mid_transforms)
	_add_multimesh("TreeFoliageTop", cone_top, pine_mat_dark, foliage_top_transforms)


func _add_multimesh(node_name: String, mesh: Mesh, mat: Material, transforms: Array[Transform3D]) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
	var inst := MultiMeshInstance3D.new()
	inst.name = node_name
	inst.multimesh = mm
	inst.material_override = mat
	_generated_root.add_child(inst)


func _add_quad(
	st: SurfaceTool,
	p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3,
	uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2
) -> void:
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_uv(uv2)
	st.add_vertex(p2)
	st.set_uv(uv1)
	st.add_vertex(p1)

	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_uv(uv2)
	st.add_vertex(p2)
	st.set_uv(uv3)
	st.add_vertex(p3)


func _create_asphalt_texture() -> ImageTexture:
	var w: int = 128
	var h: int = 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42

	for y in range(h):
		for x in range(w):
			var noise: float = rng.randf_range(-0.025, 0.025)
			var c := Color(0.18 + noise, 0.19 + noise, 0.21 + noise, 1.0)
			# Crisp white road edge lines
			if (x >= 4 and x <= 7) or (x >= w - 8 and x <= w - 5):
				c = Color(0.90, 0.90, 0.87, 1.0)
			# Dashed warm-white/yellow center line (Carpathian serpentine style)
			elif x >= w / 2 - 2 and x <= w / 2 + 1 and (y % 64) < 34:
				c = Color(0.92, 0.82, 0.34, 1.0)
			img.set_pixel(x, y, c)

	var tex := ImageTexture.create_from_image(img)
	return tex


func _create_checker_texture() -> ImageTexture:
	var size: int = 64
	var cell: int = 8
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in range(size):
		for x in range(size):
			var is_white: bool = (((x / cell) + (y / cell)) % 2) == 0
			img.set_pixel(x, y, Color(0.94, 0.94, 0.92) if is_white else Color(0.10, 0.10, 0.12))
	return ImageTexture.create_from_image(img)
