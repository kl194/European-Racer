extends Path3D
class_name TrackGenerator
## Procedural closed-loop Carpathian mountain track generator built from Path3D (Curve3D).
## Generates asphalt road with procedural PBR maps & lane markings, gravel shoulders,
## gentle blended embankment, metal guardrails with collision, continuous mountain
## terrain to the horizon with collision, dense multi-tier coniferous forest,
## roadside boulders, kilometer marker posts, start/finish gate, and sector checkpoints.

signal start_finish_crossed(body: Node3D)
signal checkpoint_crossed(index: int, body: Node3D)

@export_group("Road Dimensions")
@export var road_width: float = 10.2
@export var shoulder_width: float = 2.6
@export var shoulder_drop: float = 0.14
@export var skirt_width: float = 4.6
@export var skirt_drop: float = 0.35
@export var sample_spacing: float = 4.0

@export_group("Guardrails")
@export var guardrail_height: float = 0.85
@export var guardrail_thickness: float = 0.22
@export var guardrail_offset: float = 0.9
@export var post_interval: int = 2

@export_group("Environment")
@export var tree_count: int = 3200
@export var rock_count: int = 320
@export var km_post_spacing: float = 60.0
@export var tree_min_clearance_from_guardrail: float = 4.6
@export var terrain_radius: float = 1350.0
@export var terrain_grid_size: int = 128
@export var random_seed: int = 1987 # ZAZ Tavria birth year

const SPATIAL_CELL_SIZE: float = 36.0

var _generated_root: Node3D
var _sample_points: Array[Vector3] = []
var _sample_forwards: Array[Vector3] = []
var _sample_rights: Array[Vector3] = []
var _sample_distances: Array[float] = []
var _total_length: float = 0.0

var _track_center: Vector2 = Vector2.ZERO
var _spatial_grid: Dictionary = {}

var _noise_base: FastNoiseLite
var _noise_detail: FastNoiseLite
var _noise_ridge: FastNoiseLite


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

	_init_terrain_noise()
	_bake_samples()
	if _sample_points.size() < 4:
		push_warning("TrackGenerator: curve has too few samples.")
		return

	_build_spatial_grid()
	_build_road_mesh_and_collision()
	_build_shoulders_and_embankment()
	_build_guardrails()
	_build_start_finish_gate()
	_build_checkpoints()
	_build_carpathian_terrain_and_collision()
	_build_kilometer_posts()
	_build_coniferous_trees()
	_build_roadside_boulders()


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


func _init_terrain_noise() -> void:
	_noise_base = FastNoiseLite.new()
	_noise_base.seed = random_seed
	_noise_base.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_base.frequency = 0.0020
	_noise_base.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_base.fractal_octaves = 4
	_noise_base.fractal_lacunarity = 2.05
	_noise_base.fractal_gain = 0.50

	_noise_detail = FastNoiseLite.new()
	_noise_detail.seed = random_seed + 101
	_noise_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_detail.frequency = 0.0115
	_noise_detail.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise_detail.fractal_octaves = 3
	_noise_detail.fractal_gain = 0.45

	_noise_ridge = FastNoiseLite.new()
	_noise_ridge.seed = random_seed + 257
	_noise_ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise_ridge.frequency = 0.0014
	_noise_ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_noise_ridge.fractal_octaves = 3
	_noise_ridge.fractal_gain = 0.48


func _create_default_carpathian_curve() -> void:
	curve = Curve3D.new()
	# Expanded closed Carpathian mountain loop (~2.2 km):
	# Long high-speed opening straight, sweeping ridge arcs, S-bend, and two wide hairpins.
	var pts: Array[Vector3] = [
		Vector3(0, 0, 0),            # Start/Finish straight heading +Z
		Vector3(0, 1.5, 95),         # Fast opening straight
		Vector3(22, 4, 195),         # Sweeping right arc
		Vector3(95, 8, 258),
		Vector3(195, 13, 275),       # Fast ridge crest
		Vector3(295, 17, 235),
		Vector3(335, 22, 150),       # Approach to Hairpin 1
		Vector3(285, 26, 82),        # Long sweeping Hairpin 1 apex
		Vector3(215, 29, 98),        # Climbing exit from Hairpin 1
		Vector3(165, 30, 48),        # Technical S-bend
		Vector3(195, 27, -28),
		Vector3(275, 23, -72),       # Sweeping valley descent
		Vector3(330, 18, -155),
		Vector3(305, 13, -255),      # Fast outer arc
		Vector3(210, 9, -315),
		Vector3(95, 6, -295),        # Approach to Hairpin 2
		Vector3(38, 8, -225),        # Long sweeping Hairpin 2 apex
		Vector3(-28, 11, -245),      # Climbing exit from Hairpin 2
		Vector3(-115, 10, -290),
		Vector3(-205, 6, -248),      # Long western high-speed section
		Vector3(-225, 2, -145),
		Vector3(-165, -1, -68),
		Vector3(-75, -1, -68),       # Final sweeper onto main straight
		Vector3(-18, -0.5, -36),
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

	var min_x: float = INF
	var max_x: float = -INF
	var min_z: float = INF
	var max_z: float = -INF

	for i in range(count):
		var d: float = float(i) * step
		var p: Vector3 = closed_curve.sample_baked(d, true)
		_sample_points.append(p)
		_sample_distances.append(d)
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)
		min_z = minf(min_z, p.z)
		max_z = maxf(max_z, p.z)

	_track_center = Vector2((min_x + max_x) * 0.5, (min_z + max_z) * 0.5)

	for i in range(count):
		var prev_p: Vector3 = _sample_points[(i - 1 + count) % count]
		var next_p: Vector3 = _sample_points[(i + 1) % count]
		var fwd: Vector3 = (next_p - prev_p)
		fwd.y *= 0.65
		fwd = fwd.normalized()
		var right: Vector3 = Vector3.UP.cross(fwd).normalized()
		_sample_forwards.append(fwd)
		_sample_rights.append(right)


func _build_spatial_grid() -> void:
	_spatial_grid.clear()
	for i in range(_sample_points.size()):
		var p: Vector3 = _sample_points[i]
		var key := Vector2i(int(floor(p.x / SPATIAL_CELL_SIZE)), int(floor(p.z / SPATIAL_CELL_SIZE)))
		if not _spatial_grid.has(key):
			_spatial_grid[key] = []
		var bucket: Array = _spatial_grid[key]
		bucket.append(i)


## Returns Vector2(horizontal_dist_to_road, road_y_at_closest_point) using spatial buckets.
## Falls back to a large distance if outside the neighborhood radius.
func _query_nearest_road(wx: float, wz: float, search_cells: int = 2) -> Vector2:
	var cx: int = int(floor(wx / SPATIAL_CELL_SIZE))
	var cz: int = int(floor(wz / SPATIAL_CELL_SIZE))
	var best_d_sq: float = INF
	var best_y: float = 0.0

	for dz in range(-search_cells, search_cells + 1):
		for dx in range(-search_cells, search_cells + 1):
			var key := Vector2i(cx + dx, cz + dz)
			if not _spatial_grid.has(key):
				continue
			var bucket: Array = _spatial_grid[key]
			for idx in bucket:
				var sp: Vector3 = _sample_points[idx]
				var rx: float = wx - sp.x
				var rz: float = wz - sp.z
				var d_sq: float = rx * rx + rz * rz
				if d_sq < best_d_sq:
					best_d_sq = d_sq
					best_y = sp.y

	if best_d_sq == INF:
		return Vector2(9999.0, 0.0)
	return Vector2(sqrt(best_d_sq), best_y)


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

		var v0: float = _sample_distances[i] * 0.11
		var v1: float = (_total_length if j == 0 else _sample_distances[j]) * 0.11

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
	road_mat.albedo_texture = _create_asphalt_albedo_texture()
	road_mat.normal_enabled = true
	road_mat.normal_scale = 0.65
	road_mat.normal_texture = _create_noise_normal_texture(256, 0.08, 4.0, 401)
	road_mat.roughness = 1.0
	road_mat.roughness_texture = _create_noise_roughness_texture(256, 0.06, 0.72, 0.94, 402)
	road_mat.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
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
		var v0_sh: float = _sample_distances[i] * 0.36
		var v1_sh: float = (_total_length if j == 0 else _sample_distances[j]) * 0.36
		var u_sh: float = shoulder_width * 0.36

		var v0_sk: float = _sample_distances[i] * 0.22
		var v1_sk: float = (_total_length if j == 0 else _sample_distances[j]) * 0.22
		var u_sk: float = skirt_width * 0.22

		for side in [-1.0, 1.0]:
			var inner_i: Vector3 = _sample_points[i] + _sample_rights[i] * (half_w * side)
			var outer_i: Vector3 = _sample_points[i] + _sample_rights[i] * ((half_w + shoulder_width) * side) + Vector3.DOWN * shoulder_drop
			var inner_j: Vector3 = _sample_points[j] + _sample_rights[j] * (half_w * side)
			var outer_j: Vector3 = _sample_points[j] + _sample_rights[j] * ((half_w + shoulder_width) * side) + Vector3.DOWN * shoulder_drop

			if side > 0.0:
				_add_quad(st_shoulder, inner_i, outer_i, inner_j, outer_j, Vector2(0, v0_sh), Vector2(u_sh, v0_sh), Vector2(0, v1_sh), Vector2(u_sh, v1_sh))
			else:
				_add_quad(st_shoulder, outer_i, inner_i, outer_j, inner_j, Vector2(0, v0_sh), Vector2(u_sh, v0_sh), Vector2(0, v1_sh), Vector2(u_sh, v1_sh))

			shoulder_faces.append(inner_i)
			shoulder_faces.append(outer_i)
			shoulder_faces.append(inner_j)
			shoulder_faces.append(outer_i)
			shoulder_faces.append(outer_j)
			shoulder_faces.append(inner_j)

			# Gentle low grass berm that blends directly into the flattened terrain right beside the shoulder.
			var skirt_i: Vector3 = outer_i + _sample_rights[i] * (skirt_width * side) + Vector3.DOWN * skirt_drop
			var skirt_j: Vector3 = outer_j + _sample_rights[j] * (skirt_width * side) + Vector3.DOWN * skirt_drop
			if side > 0.0:
				_add_quad(st_skirt, outer_i, skirt_i, outer_j, skirt_j, Vector2(0, v0_sk), Vector2(u_sk, v0_sk), Vector2(0, v1_sk), Vector2(u_sk, v1_sk))
			else:
				_add_quad(st_skirt, skirt_i, outer_i, skirt_j, outer_j, Vector2(0, v0_sk), Vector2(u_sk, v0_sk), Vector2(0, v1_sk), Vector2(u_sk, v1_sk))

	st_shoulder.generate_normals()
	var shoulder_mat := StandardMaterial3D.new()
	shoulder_mat.albedo_color = Color(0.46, 0.41, 0.34)
	shoulder_mat.albedo_texture = _create_noise_albedo_texture(128, 0.14, Color(0.68, 0.62, 0.54), Color(0.95, 0.90, 0.82), 501)
	shoulder_mat.normal_enabled = true
	shoulder_mat.normal_scale = 0.65
	shoulder_mat.normal_texture = _create_noise_normal_texture(128, 0.18, 4.5, 502)
	shoulder_mat.uv1_scale = Vector3(1.0, 1.0, 1.0)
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
	skirt_mat.albedo_color = Color(0.20, 0.29, 0.15)
	skirt_mat.albedo_texture = _create_noise_albedo_texture(128, 0.10, Color(0.75, 0.80, 0.72), Color(1.0, 1.0, 0.96), 601)
	skirt_mat.normal_enabled = true
	skirt_mat.normal_scale = 0.5
	skirt_mat.normal_texture = _create_noise_normal_texture(128, 0.14, 4.0, 602)
	skirt_mat.uv1_scale = Vector3(1.0, 1.0, 1.0)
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
	rail_mat.albedo_color = Color(0.52, 0.54, 0.56)
	rail_mat.metallic = 0.4
	rail_mat.roughness = 0.6
	rail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.26, 0.28, 0.30)
	post_mat.metallic = 0.38
	post_mat.roughness = 0.68

	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.14, guardrail_height + 0.16, 0.14)

	var post_transforms: Array[Transform3D] = []

	for i in range(n):
		var j: int = (i + 1) % n
		for side in [-1.0, 1.0]:
			var base_i: Vector3 = _sample_points[i] + _sample_rights[i] * (edge_dist * side)
			var base_j: Vector3 = _sample_points[j] + _sample_rights[j] * (edge_dist * side)
			var bot_i: Vector3 = base_i + Vector3.UP * 0.38
			var top_i: Vector3 = base_i + Vector3.UP * guardrail_height
			var bot_j: Vector3 = base_j + Vector3.UP * 0.38
			var top_j: Vector3 = base_j + Vector3.UP * guardrail_height

			# Inner beam face
			_add_quad(rail_st, bot_i, top_i, bot_j, top_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
			# Top cap strip for thickness
			var out_i: Vector3 = _sample_rights[i] * (guardrail_thickness * side)
			var out_j: Vector3 = _sample_rights[j] * (guardrail_thickness * side)
			_add_quad(rail_st, top_i, top_i + out_i, top_j, top_j + out_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))

			# Collision wall (tall enough to keep cars from hopping over on bumps)
			var col_bot_i: Vector3 = base_i + Vector3.DOWN * 0.35
			var col_top_i: Vector3 = base_i + Vector3.UP * 1.45
			var col_bot_j: Vector3 = base_j + Vector3.DOWN * 0.35
			var col_top_j: Vector3 = base_j + Vector3.UP * 1.45
			rail_faces.append(col_bot_i)
			rail_faces.append(col_bot_j)
			rail_faces.append(col_top_i)
			rail_faces.append(col_top_i)
			rail_faces.append(col_bot_j)
			rail_faces.append(col_top_j)

			if i % post_interval == 0:
				var p_pos: Vector3 = base_i + Vector3.UP * (guardrail_height * 0.44) + out_i * 0.7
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

	_add_multimesh("GuardrailPosts", post_mesh, post_mat, post_transforms)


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
	pillar_mat.roughness = 0.52

	var banner_mat := StandardMaterial3D.new()
	banner_mat.albedo_texture = _create_checker_texture()
	banner_mat.roughness = 0.62

	var half_span: float = road_width * 0.5 + 0.75
	for side in [-1.0, 1.0]:
		var p_mesh := BoxMesh.new()
		p_mesh.size = Vector3(0.55, 5.4, 0.55)
		var p_inst := MeshInstance3D.new()
		p_inst.mesh = p_mesh
		p_inst.position = Vector3(half_span * side, 2.7, 0.0)
		p_inst.material_override = pillar_mat
		gate.add_child(p_inst)

	var b_mesh := BoxMesh.new()
	b_mesh.size = Vector3(half_span * 2.0 + 0.7, 1.15, 0.45)
	var b_inst := MeshInstance3D.new()
	b_inst.mesh = b_mesh
	b_inst.position = Vector3(0.0, 5.05, 0.0)
	b_inst.material_override = banner_mat
	gate.add_child(b_inst)

	# Paint a crisp checkered start line on the road surface slightly ahead of spawn.
	var line_mesh := BoxMesh.new()
	line_mesh.size = Vector3(road_width - 0.6, 0.03, 1.45)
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


func _warped_grid_coord(i: int, grid_size: int, radius: float, center: float) -> float:
	# Dense vertex spacing near the track (~9m), stretching smoothly to the horizon (~1200m) with no seams.
	var t: float = (float(i) / float(grid_size)) * 2.0 - 1.0
	var warped: float = signf(t) * (absf(t) * 0.42 + absf(t) * absf(t) * absf(t) * 0.58)
	return center + warped * radius


func _build_carpathian_terrain_and_collision() -> void:
	var g: int = terrain_grid_size
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var positions: Array = []
	var uvs: Array = []
	for gz in range(g + 1):
		var row_pos: Array = []
		var row_uv: Array = []
		var wz: float = _warped_grid_coord(gz, g, terrain_radius, _track_center.y)
		for gx in range(g + 1):
			var wx: float = _warped_grid_coord(gx, g, terrain_radius, _track_center.x)
			var wy: float = _sample_terrain_height(wx, wz)
			row_pos.append(Vector3(wx, wy, wz))
			row_uv.append(Vector2(wx * 0.055, wz * 0.055))
		positions.append(row_pos)
		uvs.append(row_uv)

	var collision_faces := PackedVector3Array()

	for gz in range(g):
		for gx in range(g):
			var p0: Vector3 = positions[gz][gx]
			var p1: Vector3 = positions[gz][gx + 1]
			var p2: Vector3 = positions[gz + 1][gx]
			var p3: Vector3 = positions[gz + 1][gx + 1]

			var uv0: Vector2 = uvs[gz][gx]
			var uv1: Vector2 = uvs[gz][gx + 1]
			var uv2: Vector2 = uvs[gz + 1][gx]
			var uv3: Vector2 = uvs[gz + 1][gx + 1]

			var n0: Vector3 = (p2 - p0).cross(p1 - p0).normalized()
			var n1: Vector3 = (p2 - p1).cross(p3 - p1).normalized()
			var slope0: float = 1.0 - absf(n0.y)
			var slope1: float = 1.0 - absf(n1.y)

			var c0: Color = _terrain_vertex_color(p0, slope0)
			var c1: Color = _terrain_vertex_color(p1, slope0)
			var c2: Color = _terrain_vertex_color(p2, slope0)
			var c3: Color = _terrain_vertex_color(p3, slope1)

			_add_quad_colored(st, p0, p1, p2, p3, uv0, uv1, uv2, uv3, c0, c1, c2, c3)

			# Clockwise (CW) winding from above (+Y) for Godot 4 front faces.
			collision_faces.append(p0)
			collision_faces.append(p1)
			collision_faces.append(p2)
			collision_faces.append(p1)
			collision_faces.append(p3)
			collision_faces.append(p2)

	st.generate_normals()

	var terrain_mat := StandardMaterial3D.new()
	terrain_mat.vertex_color_use_as_albedo = true
	terrain_mat.albedo_texture = _create_noise_albedo_texture(256, 0.11, Color(0.76, 0.80, 0.74), Color(1.0, 1.0, 0.96), 701)
	terrain_mat.normal_enabled = true
	terrain_mat.normal_scale = 0.75
	terrain_mat.normal_texture = _create_noise_normal_texture(256, 0.16, 5.5, 702)
	terrain_mat.roughness = 1.0
	terrain_mat.roughness_texture = _create_noise_roughness_texture(256, 0.09, 0.86, 0.99, 703)
	terrain_mat.uv1_scale = Vector3(1.0, 1.0, 1.0)
	terrain_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var inst := MeshInstance3D.new()
	inst.name = "CarpathianTerrain"
	inst.mesh = st.commit()
	inst.material_override = terrain_mat
	_generated_root.add_child(inst)

	# Solid terrain collision so the car can never fall into the void.
	var static_body := StaticBody3D.new()
	static_body.name = "TerrainCollision"
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(collision_faces)
	shape.backface_collision = true
	var col := CollisionShape3D.new()
	col.shape = shape
	static_body.add_child(col)
	_generated_root.add_child(static_body)


func _terrain_vertex_color(p: Vector3, slope: float) -> Color:
	var n_var: float = _noise_detail.get_noise_2d(p.x * 0.8, p.z * 0.8) * 0.5 + 0.5
	var meadow := Color(0.19, 0.30, 0.12)
	var deep_forest := Color(0.11, 0.21, 0.10)
	var highland_grass := Color(0.24, 0.29, 0.15)
	var rock := Color(0.35, 0.33, 0.30)
	var peak_rock := Color(0.46, 0.45, 0.43)

	var base: Color = deep_forest.lerp(meadow, clampf(n_var * 0.85, 0.0, 1.0))
	var elev_t: float = clampf((p.y - 28.0) / 95.0, 0.0, 1.0)
	base = base.lerp(highland_grass, elev_t * 0.6)

	var rock_t: float = clampf((slope - 0.18) / 0.24, 0.0, 1.0)
	base = base.lerp(rock, rock_t * 0.85)

	var peak_t: float = clampf((p.y - 110.0) / 95.0, 0.0, 1.0)
	base = base.lerp(peak_rock, peak_t * 0.72)

	return base


func _sample_terrain_height(wx: float, wz: float) -> float:
	var dist_from_center: float = Vector2(wx, wz).distance_to(_track_center)
	var base_n: float = _noise_base.get_noise_2d(wx, wz)
	var detail_n: float = _noise_detail.get_noise_2d(wx, wz)
	var ridge_n: float = _noise_ridge.get_noise_2d(wx, wz)

	# Continuous valley rising into Carpathian mountain ridges anchored below ground level.
	var ridge_factor: float = clampf((dist_from_center - 300.0) / 580.0, 0.0, 1.0)
	var ridge_curve: float = ridge_factor * ridge_factor
	var rolling: float = base_n * 22.0 + detail_n * 5.5
	var mountains: float = ridge_curve * (140.0 + maxf(ridge_n, -0.15) * 110.0 + base_n * 38.0)
	var h: float = -4.2 + rolling * (0.42 + ridge_factor * 0.85) + mountains

	# Anchor the very outer horizon skirt slightly lower so distant ridges never float above the sky line.
	var horizon_drop: float = clampf((dist_from_center - (terrain_radius * 0.88)) / (terrain_radius * 0.22), 0.0, 1.0)
	h -= horizon_drop * horizon_drop * 42.0

	# Smoothly blend terrain right up to the road shoulder so there is no pit or pedestal behind the guardrail.
	var road_info: Vector2 = _query_nearest_road(wx, wz, 2)
	var dist_to_road: float = road_info.x
	var road_y: float = road_info.y

	var inner_flat: float = road_width * 0.5 + shoulder_width + 0.4
	var outer_blend: float = inner_flat + 26.0
	if dist_to_road < outer_blend:
		var target_y: float = road_y - shoulder_drop - 0.08
		var t: float = clampf((dist_to_road - inner_flat) / (outer_blend - inner_flat), 0.0, 1.0)
		var smooth_t: float = t * t * (3.0 - 2.0 * t)
		h = lerpf(target_y, h, smooth_t)
		# Keep terrain flush below road & shoulder surface on tight hairpins.
		if dist_to_road < inner_flat + 2.8:
			h = minf(h, target_y + 0.04)

	return h


func _build_kilometer_posts() -> void:
	if km_post_spacing <= 10.0:
		return

	var post_transforms: Array[Transform3D] = []
	var cap_transforms: Array[Transform3D] = []
	var reflector_transforms: Array[Transform3D] = []

	var edge_offset: float = road_width * 0.5 + shoulder_width - 0.35
	var next_dist: float = 25.0
	var side_toggle: int = 0

	for i in range(_sample_points.size()):
		var d: float = _sample_distances[i]
		if d < next_dist:
			continue
		next_dist += km_post_spacing
		var side: float = -1.0 if (side_toggle % 2 == 0) else 1.0
		side_toggle += 1

		var sp: Vector3 = _sample_points[i]
		var right: Vector3 = _sample_rights[i]
		var fwd: Vector3 = _sample_forwards[i]
		var pos: Vector3 = sp + right * (edge_offset * side)
		var ground_y: float = _sample_terrain_height(pos.x, pos.z)
		var base_y: float = maxf(ground_y, sp.y - shoulder_drop - 0.12)
		var basis := Basis(right, Vector3.UP, fwd)

		post_transforms.append(Transform3D(basis, Vector3(pos.x, base_y + 0.42, pos.z)))
		cap_transforms.append(Transform3D(basis, Vector3(pos.x, base_y + 0.88, pos.z)))
		reflector_transforms.append(Transform3D(basis, Vector3(pos.x, base_y + 0.72, pos.z) - right * (0.08 * side)))

	if post_transforms.is_empty():
		return

	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.16, 0.90, 0.14)
	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.84, 0.83, 0.79)
	post_mat.roughness = 0.86

	var cap_mesh := BoxMesh.new()
	cap_mesh.size = Vector3(0.17, 0.14, 0.15)
	var cap_mat := StandardMaterial3D.new()
	cap_mat.albedo_color = Color(0.14, 0.14, 0.16)
	cap_mat.roughness = 0.65

	var refl_mesh := BoxMesh.new()
	refl_mesh.size = Vector3(0.03, 0.12, 0.08)
	var refl_mat := StandardMaterial3D.new()
	refl_mat.albedo_color = Color(0.95, 0.25, 0.15)
	refl_mat.emission_enabled = true
	refl_mat.emission = Color(0.95, 0.22, 0.12)
	refl_mat.emission_energy_multiplier = 0.9
	refl_mat.roughness = 0.3

	_add_multimesh("KilometerPosts", post_mesh, post_mat, post_transforms)
	_add_multimesh("KilometerPostCaps", cap_mesh, cap_mat, cap_transforms)
	_add_multimesh("KilometerPostReflectors", refl_mesh, refl_mat, reflector_transforms)


func _build_coniferous_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed

	var trunk_transforms: Array[Transform3D] = []
	var tier1_transforms: Array[Transform3D] = []
	var tier2_transforms: Array[Transform3D] = []
	var tier3_transforms: Array[Transform3D] = []
	var tier4_transforms: Array[Transform3D] = []

	var color_low: Array[Color] = []
	var color_mid: Array[Color] = []
	var color_top: Array[Color] = []

	var min_dist: float = road_width * 0.5 + guardrail_offset + tree_min_clearance_from_guardrail
	var sample_count: int = _sample_points.size()
	var attempts: int = 0
	var max_attempts: int = tree_count * 10

	while trunk_transforms.size() < tree_count and attempts < max_attempts:
		attempts += 1
		var tx: float
		var tz: float
		if rng.randf() < 0.82:
			# Lush dense forest framing the road corridor.
			var sp: Vector3 = _sample_points[rng.randi() % sample_count]
			var side_angle: float = rng.randf_range(0.0, TAU)
			var offset_dist: float = rng.randf_range(min_dist, 120.0)
			tx = sp.x + cos(side_angle) * offset_dist
			tz = sp.z + sin(side_angle) * offset_dist
		else:
			# Distant slopes across the valley.
			var angle: float = rng.randf_range(0.0, TAU)
			var radius: float = rng.randf_range(120.0, 580.0)
			tx = _track_center.x + cos(angle) * radius
			tz = _track_center.y + sin(angle) * radius

		var road_info: Vector2 = _query_nearest_road(tx, tz, 2)
		if road_info.x < min_dist:
			continue

		var ty: float = _sample_terrain_height(tx, tz) - 0.35
		# Keep trees below the rocky alpine peaks.
		if ty > 112.0:
			continue

		var s: float = rng.randf_range(0.7, 1.6)
		var sy: float = s * rng.randf_range(0.88, 1.24)
		var yaw: float = rng.randf_range(0.0, TAU)
		var lean_x: float = rng.randf_range(-0.045, 0.045)
		var lean_z: float = rng.randf_range(-0.045, 0.045)
		var b := Basis.from_euler(Vector3(lean_x, yaw, lean_z)).scaled(Vector3(s, sy, s))

		trunk_transforms.append(Transform3D(b, Vector3(tx, ty + 1.35 * sy, tz)))
		tier1_transforms.append(Transform3D(b, Vector3(tx, ty + 2.55 * sy, tz)))
		tier2_transforms.append(Transform3D(b, Vector3(tx, ty + 4.05 * sy, tz)))
		tier3_transforms.append(Transform3D(b, Vector3(tx, ty + 5.35 * sy, tz)))
		tier4_transforms.append(Transform3D(b, Vector3(tx, ty + 6.50 * sy, tz)))

		# Deep, natural dark Carpathian spruce needle tones (no pastel wash-out).
		var hue_shift: float = rng.randf_range(-0.015, 0.015)
		var val_mult: float = rng.randf_range(0.75, 1.12)
		color_low.append(Color(clampf(0.035 + hue_shift * 0.4, 0.02, 0.09) * val_mult, clampf(0.095 + hue_shift, 0.05, 0.16) * val_mult, clampf(0.052 - hue_shift * 0.2, 0.03, 0.10) * val_mult))
		color_mid.append(Color(clampf(0.048 + hue_shift * 0.4, 0.03, 0.11) * val_mult, clampf(0.125 + hue_shift, 0.07, 0.20) * val_mult, clampf(0.065 - hue_shift * 0.2, 0.04, 0.12) * val_mult))
		color_top.append(Color(clampf(0.062 + hue_shift * 0.3, 0.04, 0.13) * val_mult, clampf(0.150 + hue_shift, 0.09, 0.23) * val_mult, clampf(0.078 - hue_shift * 0.2, 0.05, 0.14) * val_mult))

	if trunk_transforms.is_empty():
		return

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.20
	trunk_mesh.bottom_radius = 0.38
	trunk_mesh.height = 2.9
	trunk_mesh.radial_segments = 6

	var cone1 := CylinderMesh.new()
	cone1.top_radius = 0.35
	cone1.bottom_radius = 2.25
	cone1.height = 2.7
	cone1.radial_segments = 8

	var cone2 := CylinderMesh.new()
	cone2.top_radius = 0.25
	cone2.bottom_radius = 1.75
	cone2.height = 2.5
	cone2.radial_segments = 8

	var cone3 := CylinderMesh.new()
	cone3.top_radius = 0.16
	cone3.bottom_radius = 1.28
	cone3.height = 2.2
	cone3.radial_segments = 7

	var cone4 := CylinderMesh.new()
	cone4.top_radius = 0.0
	cone4.bottom_radius = 0.82
	cone4.height = 2.0
	cone4.radial_segments = 7

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.20, 0.14, 0.09)
	trunk_mat.roughness = 0.97

	var foliage_mat := StandardMaterial3D.new()
	foliage_mat.vertex_color_use_as_albedo = true
	foliage_mat.roughness = 0.96
	foliage_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED

	_add_multimesh("TreeTrunks", trunk_mesh, trunk_mat, trunk_transforms)
	_add_multimesh_colored("TreeFoliageTier1", cone1, foliage_mat, tier1_transforms, color_low)
	_add_multimesh_colored("TreeFoliageTier2", cone2, foliage_mat, tier2_transforms, color_mid)
	_add_multimesh_colored("TreeFoliageTier3", cone3, foliage_mat, tier3_transforms, color_low)
	_add_multimesh_colored("TreeFoliageTier4", cone4, foliage_mat, tier4_transforms, color_top)


func _build_roadside_boulders() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed + 777

	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []

	var min_dist: float = road_width * 0.5 + guardrail_offset + 1.8
	var sample_count: int = _sample_points.size()
	var attempts: int = 0

	while transforms.size() < rock_count and attempts < rock_count * 10:
		attempts += 1
		var rx: float
		var rz: float
		if rng.randf() < 0.72:
			var sp: Vector3 = _sample_points[rng.randi() % sample_count]
			var side_angle: float = rng.randf_range(0.0, TAU)
			var offset_dist: float = rng.randf_range(min_dist, 34.0)
			rx = sp.x + cos(side_angle) * offset_dist
			rz = sp.z + sin(side_angle) * offset_dist
		else:
			var angle: float = rng.randf_range(0.0, TAU)
			var radius: float = rng.randf_range(40.0, 420.0)
			rx = _track_center.x + cos(angle) * radius
			rz = _track_center.y + sin(angle) * radius

		var road_info: Vector2 = _query_nearest_road(rx, rz, 2)
		if road_info.x < min_dist:
			continue

		var ry: float = _sample_terrain_height(rx, rz)
		var sx: float = rng.randf_range(0.55, 2.15)
		var sy: float = sx * rng.randf_range(0.45, 0.85)
		var sz: float = sx * rng.randf_range(0.75, 1.35)
		var basis := Basis.from_euler(Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.0, TAU), rng.randf_range(-0.4, 0.4))).scaled(Vector3(sx, sy, sz))
		transforms.append(Transform3D(basis, Vector3(rx, ry + sy * 0.25, rz)))

		var shade: float = rng.randf_range(0.32, 0.56)
		var warm: float = rng.randf_range(-0.03, 0.04)
		colors.append(Color(shade + warm, shade + warm * 0.5, shade - warm * 0.4))

	if transforms.is_empty():
		return

	var rock_mesh := _create_rock_mesh()
	var rock_mat := StandardMaterial3D.new()
	rock_mat.vertex_color_use_as_albedo = true
	rock_mat.normal_enabled = true
	rock_mat.normal_scale = 0.65
	rock_mat.normal_texture = _create_noise_normal_texture(128, 0.14, 5.0, 808)
	rock_mat.roughness = 0.94

	_add_multimesh_colored("RoadsideBoulders", rock_mesh, rock_mat, transforms, colors)


func _create_rock_mesh() -> ArrayMesh:
	var sphere := SphereMesh.new()
	sphere.radius = 0.72
	sphere.height = 1.15
	sphere.radial_segments = 7
	sphere.rings = 5

	var st := SurfaceTool.new()
	st.create_from(sphere, 0)
	var arr_mesh: ArrayMesh = st.commit()
	var arrays: Array = arr_mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed + 909
	for i in range(verts.size()):
		var v: Vector3 = verts[i]
		var n: float = sin(v.x * 4.2 + v.y * 3.1) * cos(v.z * 3.9 - v.x * 2.4) * 0.18
		verts[i] = v * (1.0 + n)
	arrays[Mesh.ARRAY_VERTEX] = verts

	var out_mesh := ArrayMesh.new()
	out_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var st_norm := SurfaceTool.new()
	st_norm.create_from(out_mesh, 0)
	st_norm.generate_normals()
	return st_norm.commit()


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


func _add_multimesh_colored(
	node_name: String,
	mesh: Mesh,
	mat: Material,
	transforms: Array[Transform3D],
	colors: Array[Color]
) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in range(transforms.size()):
		mm.set_instance_transform(i, transforms[i])
		mm.set_instance_color(i, colors[i])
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
	# Clockwise (CW) winding from above (+Y) for Godot 4 front faces & upward normals.
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_uv(uv2)
	st.add_vertex(p2)

	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_uv(uv3)
	st.add_vertex(p3)
	st.set_uv(uv2)
	st.add_vertex(p2)


func _add_quad_colored(
	st: SurfaceTool,
	p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3,
	uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2,
	c0: Color, c1: Color, c2: Color, c3: Color
) -> void:
	# Clockwise (CW) winding from above (+Y) for Godot 4 front faces & upward normals.
	st.set_color(c0)
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_color(c1)
	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_color(c2)
	st.set_uv(uv2)
	st.add_vertex(p2)

	st.set_color(c1)
	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_color(c3)
	st.set_uv(uv3)
	st.add_vertex(p3)
	st.set_color(c2)
	st.set_uv(uv2)
	st.add_vertex(p2)


func _create_asphalt_albedo_texture() -> ImageTexture:
	var w: int = 256
	var h: int = 256
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)

	var grain := FastNoiseLite.new()
	grain.seed = 42
	grain.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	grain.frequency = 0.22
	grain.fractal_octaves = 3

	var wear := FastNoiseLite.new()
	wear.seed = 84
	wear.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	wear.frequency = 0.035

	for y in range(h):
		for x in range(w):
			var u: float = float(x) / float(w)
			var g: float = grain.get_noise_2d(float(x), float(y)) * 0.032
			var wr: float = wear.get_noise_2d(float(x) * 0.5, float(y) * 0.25) * 0.022
			# Subtle dark tire-track wear along each lane.
			var lane_l: float = exp(-pow((u - 0.27) / 0.11, 2.0))
			var lane_r: float = exp(-pow((u - 0.73) / 0.11, 2.0))
			var track_darken: float = (lane_l + lane_r) * 0.028
			var base: float = 0.18 + g + wr - track_darken
			var c := Color(base, base + 0.008, base + 0.018, 1.0)

			# Crisp white road edge lines
			if (x >= 8 and x <= 14) or (x >= w - 15 and x <= w - 9):
				c = Color(0.89, 0.89, 0.85, 1.0).lerp(c, 0.12)
			# Dashed warm-yellow Carpathian center line
			elif x >= w / 2 - 4 and x <= w / 2 + 3 and (y % 128) < 66:
				c = Color(0.92, 0.80, 0.30, 1.0).lerp(c, 0.10)
			img.set_pixel(x, y, c)

	var tex := ImageTexture.create_from_image(img)
	return tex


func _create_noise_albedo_texture(
	size: int,
	freq: float,
	col_dark: Color,
	col_light: Color,
	noise_seed: int
) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_octaves = 4

	var grad := Gradient.new()
	grad.set_color(0, col_dark)
	grad.set_color(1, col_light)

	var tex := NoiseTexture2D.new()
	tex.width = size
	tex.height = size
	tex.seamless = true
	tex.noise = noise
	tex.color_ramp = grad
	return tex


func _create_noise_normal_texture(
	size: int,
	freq: float,
	bump_strength: float,
	noise_seed: int
) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_octaves = 4

	var tex := NoiseTexture2D.new()
	tex.width = size
	tex.height = size
	tex.seamless = true
	tex.as_normal_map = true
	tex.bump_strength = bump_strength
	tex.noise = noise
	return tex


func _create_noise_roughness_texture(
	size: int,
	freq: float,
	r_min: float,
	r_max: float,
	noise_seed: int
) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_octaves = 3

	var grad := Gradient.new()
	grad.set_color(0, Color(r_min, r_min, r_min, 1.0))
	grad.set_color(1, Color(r_max, r_max, r_max, 1.0))

	var tex := NoiseTexture2D.new()
	tex.width = size
	tex.height = size
	tex.seamless = true
	tex.noise = noise
	tex.color_ramp = grad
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
