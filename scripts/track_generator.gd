extends Path3D
class_name TrackGenerator
## Procedural closed-loop Carpathian mountain track generator built from Path3D (Curve3D).
## Generates asphalt road with high-res procedural PBR maps & lane markings, gravel shoulders,
## gentle blended embankment, W-beam metal guardrails with reflectors and collision,
## dramatic Carpathian mountain pass terrain rising closely on both sides of the road,
## illuminated concrete mountain tunnel with portals, dense multi-tier coniferous forest,
## alpine shrubs, roadside boulders, chevron curve warning signs, kilometer marker posts,
## start/finish gate, and sector checkpoints.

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
@export var guardrail_thickness: float = 0.24
@export var guardrail_offset: float = 0.9
@export var post_interval: int = 2

@export_group("Tunnel")
@export var tunnel_enabled: bool = true
@export var tunnel_start_ratio: float = 0.14
@export var tunnel_end_ratio: float = 0.21
@export var tunnel_arch_height: float = 7.6
@export var tunnel_wall_margin: float = 1.6
@export var tunnel_arch_segments: int = 12
@export var tunnel_light_spacing: float = 18.0
@export var tunnel_omni_spacing: float = 36.0

@export_group("Environment")
@export var tree_count: int = 6200
@export var shrub_count: int = 1500
@export var rock_count: int = 560
@export var km_post_spacing: float = 50.0
@export var tree_min_clearance_from_guardrail: float = 7.2
@export var terrain_radius: float = 1350.0
@export var terrain_grid_size: int = 160
@export var random_seed: int = 1987 # ZAZ Tavria birth year

const SPATIAL_CELL_SIZE: float = 36.0

var _generated_root: Node3D
var _sample_points: Array[Vector3] = []
var _sample_forwards: Array[Vector3] = []
var _sample_rights: Array[Vector3] = []
var _sample_distances: Array[float] = []
var _total_length: float = 0.0

var _tunnel_start_idx: int = -1
var _tunnel_end_idx: int = -1
var _tunnel_mid_idx: int = -1

var _track_center: Vector2 = Vector2.ZERO
var _spatial_grid: Dictionary = {}
var _mountain_peaks: Array[Dictionary] = []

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

	_compute_tunnel_indices()
	_build_spatial_grid()
	_build_mountain_peaks()
	_build_road_mesh_and_collision()
	_build_shoulders_and_embankment()
	_build_guardrails()
	_build_tunnel()
	_build_start_finish_gate()
	_build_checkpoints()
	_build_carpathian_terrain_and_collision()
	_build_kilometer_posts()
	_build_curve_chevrons()
	_build_coniferous_trees()
	_build_alpine_shrubs()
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


## Returns Vector3(horizontal_dist_to_road, road_y_at_closest_point, nearest_sample_index).
func _query_nearest_road_full(wx: float, wz: float, search_cells: int = 2) -> Vector3:
	var cx: int = int(floor(wx / SPATIAL_CELL_SIZE))
	var cz: int = int(floor(wz / SPATIAL_CELL_SIZE))
	var best_d_sq: float = INF
	var best_y: float = 0.0
	var best_idx: int = -1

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
					best_idx = idx

	if best_d_sq == INF:
		return Vector3(9999.0, 0.0, -1.0)
	return Vector3(sqrt(best_d_sq), best_y, float(best_idx))


func _compute_tunnel_indices() -> void:
	if not tunnel_enabled or _sample_points.size() < 24:
		_tunnel_start_idx = -1
		_tunnel_end_idx = -1
		_tunnel_mid_idx = -1
		return
	var n: int = _sample_points.size()
	var s_ratio: float = clampf(tunnel_start_ratio, 0.04, 0.90)
	var e_ratio: float = clampf(tunnel_end_ratio, s_ratio + 0.02, 0.96)
	_tunnel_start_idx = int(floor(s_ratio * float(n)))
	_tunnel_end_idx = int(floor(e_ratio * float(n)))
	_tunnel_mid_idx = (_tunnel_start_idx + _tunnel_end_idx) / 2


func _is_tunnel_index(idx: int) -> bool:
	return _tunnel_start_idx >= 0 and idx >= _tunnel_start_idx and idx <= _tunnel_end_idx


func _is_near_tunnel_portal(wx: float, wz: float, margin_m: float = 16.0) -> bool:
	if _tunnel_start_idx < 0:
		return false
	var p_start: Vector3 = _sample_points[_tunnel_start_idx]
	var p_end: Vector3 = _sample_points[_tunnel_end_idx]
	var d_start: float = Vector2(wx - p_start.x, wz - p_start.z).length()
	var d_end: float = Vector2(wx - p_end.x, wz - p_end.z).length()
	return d_start < margin_m or d_end < margin_m


## Returns true if world XZ point lies inside the tunnel cutout corridor (including portals).
func _is_tunnel_cutout_point(wx: float, wz: float) -> bool:
	if not tunnel_enabled or _tunnel_start_idx < 0 or _tunnel_end_idx <= _tunnel_start_idx:
		return false
	var road_info: Vector3 = _query_nearest_road_full(wx, wz, 2)
	var near_idx: int = int(road_info.z)
	if near_idx < _tunnel_start_idx - 2 or near_idx > _tunnel_end_idx + 2:
		return false
	var half_cut: float = road_width * 0.5 + tunnel_wall_margin + 0.6
	return road_info.x <= half_cut


func _build_mountain_peaks() -> void:
	_mountain_peaks.clear()
	# Explicit peaks placed inside the track loop and closely flanking both sides so
	# the road visibly snakes through a Carpathian mountain pass / gorge.
	var peak_specs: Array = [
		# Interior valley massif peaks (between straights and hairpins)
		{"pos": Vector2(52.0, 95.0), "height": 88.0, "radius": 105.0},
		{"pos": Vector2(85.0, -135.0), "height": 96.0, "radius": 115.0},
		{"pos": Vector2(-95.0, -172.0), "height": 82.0, "radius": 96.0},
		# Flanking western/opening corridor peaks
		{"pos": Vector2(-118.0, 72.0), "height": 108.0, "radius": 122.0},
		{"pos": Vector2(-105.0, 210.0), "height": 126.0, "radius": 135.0},
		{"pos": Vector2(-225.0, 40.0), "height": 112.0, "radius": 128.0},
		# Southern ridge wall
		{"pos": Vector2(115.0, 385.0), "height": 142.0, "radius": 152.0},
		{"pos": Vector2(405.0, 295.0), "height": 148.0, "radius": 155.0},
		# Eastern pass wall
		{"pos": Vector2(455.0, 82.0), "height": 134.0, "radius": 142.0},
		{"pos": Vector2(450.0, -138.0), "height": 140.0, "radius": 148.0},
		# Northern & north-western alpine wall
		{"pos": Vector2(265.0, -432.0), "height": 152.0, "radius": 160.0},
		{"pos": Vector2(-15.0, -405.0), "height": 128.0, "radius": 142.0},
		{"pos": Vector2(-325.0, -255.0), "height": 138.0, "radius": 148.0},
		{"pos": Vector2(-345.0, -85.0), "height": 122.0, "radius": 136.0},
	]
	for spec in peak_specs:
		_mountain_peaks.append(spec)

	# Massive mountain ridge directly overhead of the tunnel so the road punches right through it.
	if _tunnel_mid_idx >= 0 and _tunnel_mid_idx < _sample_points.size():
		var mp: Vector3 = _sample_points[_tunnel_mid_idx]
		var t_len: float = absf(_sample_distances[_tunnel_end_idx] - _sample_distances[_tunnel_start_idx])
		_mountain_peaks.append({
			"pos": Vector2(mp.x, mp.z),
			"height": mp.y + 84.0,
			"radius": maxf(105.0, t_len * 0.72),
		})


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
	rail_mat.albedo_color = Color(0.58, 0.60, 0.62)
	rail_mat.metallic = 0.48
	rail_mat.roughness = 0.48
	rail_mat.normal_enabled = true
	rail_mat.normal_scale = 0.3
	rail_mat.normal_texture = _create_noise_normal_texture(128, 0.16, 2.5, 444)
	rail_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var post_mat := StandardMaterial3D.new()
	post_mat.albedo_color = Color(0.24, 0.26, 0.29)
	post_mat.metallic = 0.42
	post_mat.roughness = 0.64

	var post_mesh := BoxMesh.new()
	post_mesh.size = Vector3(0.14, guardrail_height + 0.18, 0.14)

	var refl_mesh := BoxMesh.new()
	refl_mesh.size = Vector3(0.05, 0.11, 0.14)
	var refl_mat := StandardMaterial3D.new()
	refl_mat.vertex_color_use_as_albedo = true
	refl_mat.emission_enabled = true
	refl_mat.emission = Color(1.0, 0.85, 0.65)
	refl_mat.emission_energy_multiplier = 0.55
	refl_mat.roughness = 0.25

	var post_transforms: Array[Transform3D] = []
	var refl_transforms: Array[Transform3D] = []
	var refl_colors: Array[Color] = []

	for i in range(n):
		var j: int = (i + 1) % n
		var inside_tunnel: bool = _is_tunnel_index(i) and _is_tunnel_index(j)
		for side in [-1.0, 1.0]:
			var base_i: Vector3 = _sample_points[i] + _sample_rights[i] * (edge_dist * side)
			var base_j: Vector3 = _sample_points[j] + _sample_rights[j] * (edge_dist * side)

			# Keep continuous collision walls outside tunnel; tunnel walls provide collision inside.
			if not inside_tunnel:
				var bot_i: Vector3 = base_i + Vector3.UP * 0.36
				var mid_i: Vector3 = base_i + Vector3.UP * 0.61
				var top_i: Vector3 = base_i + Vector3.UP * guardrail_height
				var bot_j: Vector3 = base_j + Vector3.UP * 0.36
				var mid_j: Vector3 = base_j + Vector3.UP * 0.61
				var top_j: Vector3 = base_j + Vector3.UP * guardrail_height

				var out_i: Vector3 = _sample_rights[i] * (guardrail_thickness * side)
				var out_j: Vector3 = _sample_rights[j] * (guardrail_thickness * side)
				var rib_i: Vector3 = _sample_rights[i] * (0.06 * side)
				var rib_j: Vector3 = _sample_rights[j] * (0.06 * side)

				# Subtle W-beam profile (lower ridge, recessed center valley, upper ridge + top cap)
				_add_quad(rail_st, bot_i, mid_i + rib_i, bot_j, mid_j + rib_j, Vector2(0, 0), Vector2(0, 0.5), Vector2(1, 0), Vector2(1, 0.5))
				_add_quad(rail_st, mid_i + rib_i, top_i, mid_j + rib_j, top_j, Vector2(0, 0.5), Vector2(0, 1), Vector2(1, 0.5), Vector2(1, 1))
				_add_quad(rail_st, top_i, top_i + out_i, top_j, top_j + out_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))
				_add_quad(rail_st, bot_i + out_i, bot_i, bot_j + out_j, bot_j, Vector2(0, 0), Vector2(0, 1), Vector2(1, 0), Vector2(1, 1))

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
					var p_pos: Vector3 = base_i + Vector3.UP * (guardrail_height * 0.44) + out_i * 0.72
					var basis := Basis(_sample_rights[i], Vector3.UP, _sample_forwards[i])
					post_transforms.append(Transform3D(basis, p_pos))
					# Small reflective delineators mounted along the guardrail every 2nd post
					if i % (post_interval * 2) == 0:
						var r_pos: Vector3 = base_i + Vector3.UP * (guardrail_height + 0.09) + out_i * 0.18
						refl_transforms.append(Transform3D(basis, r_pos))
						refl_colors.append(Color(0.98, 0.32, 0.16) if side > 0.0 else Color(0.94, 0.94, 0.90))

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
	if not refl_transforms.is_empty():
		_add_multimesh_colored("GuardrailReflectors", refl_mesh, refl_mat, refl_transforms, refl_colors)


func _build_tunnel() -> void:
	if not tunnel_enabled or _tunnel_start_idx < 0 or _tunnel_end_idx <= _tunnel_start_idx:
		return

	var tunnel_root := Node3D.new()
	tunnel_root.name = "MountainTunnel"
	_generated_root.add_child(tunnel_root)

	var half_w: float = road_width * 0.5 + tunnel_wall_margin
	var curb_w: float = 0.85
	var curb_h: float = 0.42
	var spring_y: float = 2.65
	var arch_rx: float = half_w
	var arch_ry: float = tunnel_arch_height - spring_y
	var segs: int = maxi(8, tunnel_arch_segments)

	# Build normalized cross-section profile points (x_offset, y_offset) from left base to right base.
	var profile: Array[Vector2] = []
	profile.append(Vector2(-half_w, -0.45))
	for s in range(segs + 1):
		var a: float = PI - (PI * float(s) / float(segs))
		profile.append(Vector2(cos(a) * arch_rx, spring_y + sin(a) * arch_ry))
	profile.append(Vector2(half_w, -0.45))

	var shell_st := SurfaceTool.new()
	shell_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var curb_st := SurfaceTool.new()
	curb_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wall_faces := PackedVector3Array()

	var rib_transforms: Array[Transform3D] = []
	var light_transforms: Array[Transform3D] = []
	var next_light_dist: float = _sample_distances[_tunnel_start_idx] + 9.0
	var next_omni_dist: float = _sample_distances[_tunnel_start_idx] + 18.0

	for i in range(_tunnel_start_idx, _tunnel_end_idx):
		var j: int = i + 1
		var p_i: Vector3 = _sample_points[i]
		var p_j: Vector3 = _sample_points[j]
		var r_i: Vector3 = _sample_rights[i]
		var r_j: Vector3 = _sample_rights[j]
		var v0: float = (_sample_distances[i] - _sample_distances[_tunnel_start_idx]) * 0.14
		var v1: float = (_sample_distances[j] - _sample_distances[_tunnel_start_idx]) * 0.14

		for k in range(profile.size() - 1):
			var pr0: Vector2 = profile[k]
			var pr1: Vector2 = profile[k + 1]
			var q0: Vector3 = p_i + r_i * pr0.x + Vector3.UP * pr0.y
			var q1: Vector3 = p_i + r_i * pr1.x + Vector3.UP * pr1.y
			var q2: Vector3 = p_j + r_j * pr0.x + Vector3.UP * pr0.y
			var q3: Vector3 = p_j + r_j * pr1.x + Vector3.UP * pr1.y
			var u0: float = float(k) / float(profile.size() - 1) * 3.0
			var u1: float = float(k + 1) / float(profile.size() - 1) * 3.0
			_add_quad(shell_st, q0, q1, q2, q3, Vector2(u0, v0), Vector2(u1, v0), Vector2(u0, v1), Vector2(u1, v1))

			# Solid collision for the side walls (keep cars safely inside the tunnel).
			if k == 0 or k == profile.size() - 2:
				wall_faces.append(q0)
				wall_faces.append(q2)
				wall_faces.append(q1)
				wall_faces.append(q1)
				wall_faces.append(q2)
				wall_faces.append(q3)

		# Raised concrete walkway curbs along both inner walls
		for side in [-1.0, 1.0]:
			var inner_x: float = (half_w - curb_w) * side
			var outer_x: float = half_w * side
			var ib_i: Vector3 = p_i + r_i * inner_x
			var it_i: Vector3 = ib_i + Vector3.UP * curb_h
			var ot_i: Vector3 = p_i + r_i * outer_x + Vector3.UP * curb_h
			var ib_j: Vector3 = p_j + r_j * inner_x
			var it_j: Vector3 = ib_j + Vector3.UP * curb_h
			var ot_j: Vector3 = p_j + r_j * outer_x + Vector3.UP * curb_h

			_add_quad(curb_st, ib_i, it_i, ib_j, it_j, Vector2(0, v0), Vector2(0.25, v0), Vector2(0, v1), Vector2(0.25, v1))
			_add_quad(curb_st, it_i, ot_i, it_j, ot_j, Vector2(0, v0), Vector2(0.4, v0), Vector2(0, v1), Vector2(0.4, v1))

			# Curb collision face
			wall_faces.append(ib_i)
			wall_faces.append(ib_j)
			wall_faces.append(it_i)
			wall_faces.append(it_i)
			wall_faces.append(ib_j)
			wall_faces.append(it_j)

		# Structural concrete arch ribs every ~12m
		if (i - _tunnel_start_idx) % 3 == 0:
			var rib_basis := Basis(r_i, Vector3.UP, _sample_forwards[i])
			rib_transforms.append(Transform3D(rib_basis, p_i + Vector3.UP * (tunnel_arch_height - 0.16)))

		var dist_now: float = _sample_distances[i]
		if dist_now >= next_light_dist and i < _tunnel_end_idx - 2:
			next_light_dist += tunnel_light_spacing
			var l_basis := Basis(r_i, Vector3.UP, _sample_forwards[i])
			light_transforms.append(Transform3D(l_basis, p_i + Vector3.UP * (tunnel_arch_height - 0.24)))

		if dist_now >= next_omni_dist and i < _tunnel_end_idx - 3:
			next_omni_dist += tunnel_omni_spacing
			var omni := OmniLight3D.new()
			omni.position = p_i + Vector3.UP * (tunnel_arch_height - 1.15)
			omni.light_color = Color(1.0, 0.78, 0.46)
			omni.light_energy = 2.6
			omni.omni_range = 32.0
			omni.omni_attenuation = 1.15
			omni.shadow_enabled = false
			tunnel_root.add_child(omni)

	shell_st.generate_normals()
	var concrete_mat := StandardMaterial3D.new()
	concrete_mat.albedo_color = Color(0.40, 0.40, 0.39)
	concrete_mat.albedo_texture = _create_noise_albedo_texture(256, 0.08, Color(0.60, 0.59, 0.56), Color(0.95, 0.94, 0.90), 912)
	concrete_mat.normal_enabled = true
	concrete_mat.normal_scale = 0.7
	concrete_mat.normal_texture = _create_noise_normal_texture(256, 0.12, 4.2, 913)
	concrete_mat.roughness = 0.92
	concrete_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var shell_inst := MeshInstance3D.new()
	shell_inst.name = "TunnelShell"
	shell_inst.mesh = shell_st.commit()
	shell_inst.material_override = concrete_mat
	tunnel_root.add_child(shell_inst)

	curb_st.generate_normals()
	var curb_mat := StandardMaterial3D.new()
	curb_mat.albedo_color = Color(0.54, 0.53, 0.49)
	curb_mat.roughness = 0.88
	curb_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var curb_inst := MeshInstance3D.new()
	curb_inst.name = "TunnelCurbs"
	curb_inst.mesh = curb_st.commit()
	curb_inst.material_override = curb_mat
	tunnel_root.add_child(curb_inst)

	var wall_body := StaticBody3D.new()
	wall_body.name = "TunnelWallCollision"
	var wall_shape := ConcavePolygonShape3D.new()
	wall_shape.set_faces(wall_faces)
	wall_shape.backface_collision = true
	var wall_col := CollisionShape3D.new()
	wall_col.shape = wall_shape
	wall_body.add_child(wall_col)
	tunnel_root.add_child(wall_body)

	# Overhead dark concrete seam beams for visual rhythm inside the tunnel.
	if not rib_transforms.is_empty():
		var rib_mesh := BoxMesh.new()
		rib_mesh.size = Vector3(arch_rx * 1.15, 0.24, 0.42)
		var rib_mat := StandardMaterial3D.new()
		rib_mat.albedo_color = Color(0.24, 0.24, 0.24)
		rib_mat.roughness = 0.9
		_add_multimesh("TunnelCeilingRibs", rib_mesh, rib_mat, rib_transforms)

	# Warm amber sodium-style overhead tunnel light strips.
	if not light_transforms.is_empty():
		var fix_mesh := BoxMesh.new()
		fix_mesh.size = Vector3(0.45, 0.14, 2.8)
		var fix_mat := StandardMaterial3D.new()
		fix_mat.albedo_color = Color(1.0, 0.86, 0.56)
		fix_mat.emission_enabled = true
		fix_mat.emission = Color(1.0, 0.80, 0.44)
		fix_mat.emission_energy_multiplier = 2.8
		fix_mat.roughness = 0.2
		_add_multimesh("TunnelLightFixtures", fix_mesh, fix_mat, light_transforms)

	# Concrete portal headwalls & wing walls at entry and exit.
	var chevron_tex: ImageTexture = _create_hazard_stripe_texture()
	_build_tunnel_portal(tunnel_root, _tunnel_start_idx, -1.0, half_w, concrete_mat, chevron_tex)
	_build_tunnel_portal(tunnel_root, _tunnel_end_idx, 1.0, half_w, concrete_mat, chevron_tex)


func _build_tunnel_portal(
	parent: Node3D,
	sample_idx: int,
	outward_sign: float,
	half_w: float,
	concrete_mat: Material,
	chevron_tex: ImageTexture
) -> void:
	var portal := Node3D.new()
	portal.name = "TunnelPortal_Exit" if outward_sign > 0.0 else "TunnelPortal_Entry"
	var fwd: Vector3 = _sample_forwards[sample_idx]
	var right: Vector3 = _sample_rights[sample_idx]
	var basis := Basis(right, Vector3.UP, fwd)
	portal.transform = Transform3D(basis, _sample_points[sample_idx])
	parent.add_child(portal)

	var head_depth: float = 6.0
	var pier_w: float = 3.2
	var z_center: float = -outward_sign * (head_depth * 0.5 - 1.2)

	# Left & right thick concrete piers sunk deep below road level so they never float
	for side in [-1.0, 1.0]:
		var pier_h: float = tunnel_arch_height + 4.4
		var pier_mesh := BoxMesh.new()
		pier_mesh.size = Vector3(pier_w, pier_h, head_depth)
		var pier := MeshInstance3D.new()
		pier.mesh = pier_mesh
		pier.material_override = concrete_mat
		pier.position = Vector3((half_w + pier_w * 0.48) * side, pier_h * 0.5 - 2.2, z_center)
		portal.add_child(pier)

		# Retaining wing wall flaring outward into the mountainside and sunk deep into terrain
		var wing_mesh := BoxMesh.new()
		wing_mesh.size = Vector3(1.4, 7.2, 11.5)
		var wing := MeshInstance3D.new()
		wing.mesh = wing_mesh
		wing.material_override = concrete_mat
		wing.position = Vector3((half_w + 3.0) * side, 0.9, z_center + outward_sign * 5.8)
		wing.rotation_degrees = Vector3(0.0, side * outward_sign * 18.0, 0.0)
		portal.add_child(wing)

		# Red-and-white diagonal hazard chevron strip facing oncoming drivers
		var haz_mesh := BoxMesh.new()
		haz_mesh.size = Vector3(0.75, 3.0, 0.08)
		var haz_mat := StandardMaterial3D.new()
		haz_mat.albedo_texture = chevron_tex
		haz_mat.roughness = 0.55
		var haz := MeshInstance3D.new()
		haz.mesh = haz_mesh
		haz.material_override = haz_mat
		haz.position = Vector3((half_w + 0.42) * side, 1.55, z_center + outward_sign * (head_depth * 0.5 + 0.05))
		portal.add_child(haz)

	# Heavy overhead lintel / spandrel block sealing the terrain seam above the tunnel arch
	var lintel_h: float = 4.4
	var lintel_w: float = (half_w + pier_w * 0.95) * 2.0
	var lintel_mesh := BoxMesh.new()
	lintel_mesh.size = Vector3(lintel_w, lintel_h, head_depth + 0.4)
	var lintel := MeshInstance3D.new()
	lintel.mesh = lintel_mesh
	lintel.material_override = concrete_mat
	lintel.position = Vector3(0.0, tunnel_arch_height + lintel_h * 0.5 - 0.25, z_center)
	portal.add_child(lintel)

	# Dark stone parapet cap crowning the portal
	var cap_mat := StandardMaterial3D.new()
	cap_mat.albedo_color = Color(0.28, 0.28, 0.27)
	cap_mat.roughness = 0.88
	var cap_mesh := BoxMesh.new()
	cap_mesh.size = Vector3(lintel_w + 0.8, 0.55, head_depth + 0.9)
	var cap := MeshInstance3D.new()
	cap.mesh = cap_mesh
	cap.material_override = cap_mat
	cap.position = Vector3(0.0, tunnel_arch_height + lintel_h - 0.15, z_center)
	portal.add_child(cap)

	# Overhead blue highway tunnel sign plaque facing oncoming drivers
	var sign_mesh := BoxMesh.new()
	sign_mesh.size = Vector3(5.6, 1.15, 0.12)
	var sign_mat := StandardMaterial3D.new()
	sign_mat.albedo_color = Color(0.10, 0.30, 0.58)
	sign_mat.roughness = 0.42
	var sign_inst := MeshInstance3D.new()
	sign_inst.mesh = sign_mesh
	sign_inst.material_override = sign_mat
	sign_inst.position = Vector3(0.0, tunnel_arch_height + 1.0, z_center + outward_sign * (head_depth * 0.5 + 0.24))
	portal.add_child(sign_inst)

	# Crisp white inner border frame bar on the sign plaque
	var border_mesh := BoxMesh.new()
	border_mesh.size = Vector3(5.1, 0.72, 0.06)
	var border_mat := StandardMaterial3D.new()
	border_mat.albedo_color = Color(0.92, 0.93, 0.94)
	border_mat.roughness = 0.4
	var border_inst := MeshInstance3D.new()
	border_inst.mesh = border_mesh
	border_inst.material_override = border_mat
	border_inst.position = Vector3(0.0, tunnel_arch_height + 1.0, z_center + outward_sign * (head_depth * 0.5 + 0.29))
	portal.add_child(border_inst)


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
	var cutout_flags: Array = []
	for gz in range(g + 1):
		var row_pos: Array = []
		var row_uv: Array = []
		var row_cut: Array = []
		var wz: float = _warped_grid_coord(gz, g, terrain_radius, _track_center.y)
		for gx in range(g + 1):
			var wx: float = _warped_grid_coord(gx, g, terrain_radius, _track_center.x)
			var wy: float = _sample_terrain_height(wx, wz)
			row_pos.append(Vector3(wx, wy, wz))
			row_uv.append(Vector2(wx * 0.055, wz * 0.055))
			row_cut.append(_is_tunnel_cutout_point(wx, wz))
		positions.append(row_pos)
		uvs.append(row_uv)
		cutout_flags.append(row_cut)

	var collision_faces := PackedVector3Array()

	for gz in range(g):
		for gx in range(g):
			var p0: Vector3 = positions[gz][gx]
			var p1: Vector3 = positions[gz][gx + 1]
			var p2: Vector3 = positions[gz + 1][gx]
			var p3: Vector3 = positions[gz + 1][gx + 1]

			# Skip terrain quads overlapping the tunnel opening so no rock wall blocks the tunnel.
			if (
				cutout_flags[gz][gx]
				or cutout_flags[gz][gx + 1]
				or cutout_flags[gz + 1][gx]
				or cutout_flags[gz + 1][gx + 1]
			):
				continue
			var cx: float = (p0.x + p1.x + p2.x + p3.x) * 0.25
			var cz: float = (p0.z + p1.z + p2.z + p3.z) * 0.25
			if _is_tunnel_cutout_point(cx, cz):
				continue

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
	var n_strata: float = sin(p.y * 0.35 + _noise_base.get_noise_2d(p.x * 0.5, p.z * 0.5) * 4.0) * 0.5 + 0.5
	var meadow := Color(0.18, 0.29, 0.12)
	var deep_forest := Color(0.09, 0.19, 0.09)
	var highland_grass := Color(0.24, 0.28, 0.14)
	var rock_dark := Color(0.27, 0.26, 0.24)
	var rock_light := Color(0.42, 0.40, 0.37)
	var peak_rock := Color(0.54, 0.53, 0.52)
	var snow_tint := Color(0.76, 0.78, 0.82)

	var base: Color = deep_forest.lerp(meadow, clampf(n_var * 0.88, 0.0, 1.0))
	var elev_t: float = clampf((p.y - 24.0) / 85.0, 0.0, 1.0)
	base = base.lerp(highland_grass, elev_t * 0.65)

	var rock_col: Color = rock_dark.lerp(rock_light, n_strata * 0.75)
	var rock_t: float = clampf((slope - 0.14) / 0.22, 0.0, 1.0)
	base = base.lerp(rock_col, rock_t * 0.90)

	var peak_t: float = clampf((p.y - 88.0) / 80.0, 0.0, 1.0)
	base = base.lerp(peak_rock, peak_t * 0.72)

	# Light pale-granite / snow dusting on the highest Carpathian summits.
	var snow_t: float = clampf((p.y - 148.0) / 55.0, 0.0, 1.0) * clampf(1.0 - slope * 1.4, 0.2, 1.0)
	base = base.lerp(snow_tint, snow_t * 0.68)

	return base


func _sample_terrain_height(wx: float, wz: float) -> float:
	var dist_from_center: float = Vector2(wx, wz).distance_to(_track_center)
	var base_n: float = _noise_base.get_noise_2d(wx, wz)
	var detail_n: float = _noise_detail.get_noise_2d(wx, wz)
	var ridge_n: float = _noise_ridge.get_noise_2d(wx, wz)

	# Closer continuous Carpathian mountain ring so the road feels nested inside a mountain pass.
	var ridge_factor: float = clampf((dist_from_center - 220.0) / 520.0, 0.0, 1.0)
	var ridge_curve: float = ridge_factor * ridge_factor
	var rolling: float = base_n * 24.0 + detail_n * 6.5
	var mountains: float = ridge_curve * (155.0 + maxf(ridge_n, -0.15) * 125.0 + base_n * 42.0)
	var h: float = -3.8 + rolling * (0.48 + ridge_factor * 0.85) + mountains

	# Blend in sculpted interior and flanking mountain peaks so the track passes between them.
	var wp := Vector2(wx, wz)
	for peak in _mountain_peaks:
		var p_pos: Vector2 = peak["pos"]
		var p_rad: float = peak["radius"]
		var p_dist: float = wp.distance_to(p_pos)
		if p_dist < p_rad:
			var pt: float = 1.0 - (p_dist / p_rad)
			var p_shape: float = pt * pt * (3.0 - 2.0 * pt)
			var ridged_boost: float = 0.84 + clampf(ridge_n * 0.35 + detail_n * 0.12, -0.12, 0.30)
			var p_height: float = float(peak["height"]) * p_shape * ridged_boost
			h = maxf(h, p_height)

	# Anchor the very outer horizon skirt slightly lower so distant ridges never float above the sky line.
	var horizon_drop: float = clampf((dist_from_center - (terrain_radius * 0.88)) / (terrain_radius * 0.22), 0.0, 1.0)
	h -= horizon_drop * horizon_drop * 42.0

	# Guaranteed lowered corridor under road, shoulder, and guardrail so terrain never pokes through.
	# Outside the tunnel, smoothstep begins strictly beyond flat_radius with capped edge slope.
	var road_info: Vector3 = _query_nearest_road_full(wx, wz, 2)
	var dist_to_road: float = road_info.x
	var road_y: float = road_info.y
	var nearest_idx: int = int(road_info.z)

	var flat_radius: float = road_width * 0.5 + shoulder_width + 1.5
	var outer_blend: float = flat_radius + 34.0
	var corridor_y: float = road_y - 0.35

	var tunnel_depth: float = 0.0
	if nearest_idx >= 0 and _is_tunnel_index(nearest_idx):
		var edge_dist_idx: int = mini(nearest_idx - _tunnel_start_idx, _tunnel_end_idx - nearest_idx)
		tunnel_depth = clampf(float(edge_dist_idx) / 4.5, 0.0, 1.0)
		tunnel_depth = tunnel_depth * tunnel_depth * (3.0 - 2.0 * tunnel_depth)

	if dist_to_road <= flat_radius:
		if tunnel_depth > 0.0:
			# Inside the tunnel: quads overlapping the road are cut out; lift side/roof terrain above arch.
			var roof_min: float = road_y + tunnel_arch_height + 2.8 + tunnel_depth * 22.0
			h = maxf(h, roof_min)
		else:
			h = corridor_y
	elif dist_to_road < outer_blend:
		var t: float = clampf((dist_to_road - flat_radius) / (outer_blend - flat_radius), 0.0, 1.0)
		var smooth_t: float = t * t * (3.0 - 2.0 * t)
		if tunnel_depth > 0.0:
			var roof_min: float = road_y + tunnel_arch_height + 2.8 + tunnel_depth * 22.0
			var ridge_h: float = maxf(h, roof_min)
			h = lerpf(corridor_y, ridge_h, tunnel_depth)
		else:
			h = lerpf(corridor_y, h, smooth_t)
			# Limit rise right outside flat_radius so diagonal grid triangles never slice across the guardrail.
			var max_edge_y: float = corridor_y + (dist_to_road - flat_radius) * 0.42
			h = minf(h, max_edge_y)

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
		if _is_tunnel_index(i):
			continue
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


func _build_curve_chevrons() -> void:
	var n: int = _sample_points.size()
	if n < 12:
		return

	var pole_transforms: Array[Transform3D] = []
	var sign_transforms: Array[Transform3D] = []
	var edge_offset: float = road_width * 0.5 + shoulder_width + 0.35

	for i in range(0, n, 4):
		if _is_tunnel_index(i):
			continue
		var prev_fwd: Vector3 = _sample_forwards[(i - 2 + n) % n]
		var next_fwd: Vector3 = _sample_forwards[(i + 2) % n]
		var pf := Vector2(prev_fwd.x, prev_fwd.z).normalized()
		var nf := Vector2(next_fwd.x, next_fwd.z).normalized()
		var cross_y: float = pf.x * nf.y - pf.y * nf.x
		var turn_mag: float = absf(cross_y)
		if turn_mag < 0.11:
			continue

		# Place chevron sign on the outside of the bend, facing oncoming traffic.
		# Since _sample_rights = UP x fwd, cross_y < 0 turns toward +right (outside is -right).
		var outer_side: float = 1.0 if cross_y > 0.0 else -1.0
		var sp: Vector3 = _sample_points[i]
		var right: Vector3 = _sample_rights[i]
		var fwd: Vector3 = _sample_forwards[i]
		var pos: Vector3 = sp + right * (edge_offset * outer_side)
		var base_y: float = sp.y - shoulder_drop
		var sign_basis := Basis(right, Vector3.UP, fwd)

		pole_transforms.append(Transform3D(sign_basis, Vector3(pos.x, base_y + 0.95, pos.z)))
		sign_transforms.append(Transform3D(sign_basis, Vector3(pos.x, base_y + 1.65, pos.z)))

	if pole_transforms.is_empty():
		return

	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.055
	pole_mesh.bottom_radius = 0.065
	pole_mesh.height = 1.9
	pole_mesh.radial_segments = 6
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.32, 0.34, 0.36)
	pole_mat.metallic = 0.45
	pole_mat.roughness = 0.58

	var sign_mesh := BoxMesh.new()
	sign_mesh.size = Vector3(0.95, 0.72, 0.07)
	var sign_mat := StandardMaterial3D.new()
	sign_mat.albedo_texture = _create_chevron_sign_texture()
	sign_mat.roughness = 0.42

	_add_multimesh("ChevronPoles", pole_mesh, pole_mat, pole_transforms)
	_add_multimesh("ChevronSigns", sign_mesh, sign_mat, sign_transforms)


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
	var max_attempts: int = tree_count * 12

	while trunk_transforms.size() < tree_count and attempts < max_attempts:
		attempts += 1
		var tx: float
		var tz: float
		var roll: float = rng.randf()
		if roll < 0.58:
			# Ultra-dense forest framing both sides of the road corridor.
			var sp: Vector3 = _sample_points[rng.randi() % sample_count]
			var side_angle: float = rng.randf_range(0.0, TAU)
			var offset_dist: float = rng.randf_range(min_dist, 92.0)
			tx = sp.x + cos(side_angle) * offset_dist
			tz = sp.z + sin(side_angle) * offset_dist
		elif roll < 0.86:
			# Lush mid-slope forest climbing the flanking & interior mountain walls.
			var sp2: Vector3 = _sample_points[rng.randi() % sample_count]
			var side_angle2: float = rng.randf_range(0.0, TAU)
			var offset_dist2: float = rng.randf_range(65.0, 210.0)
			tx = sp2.x + cos(side_angle2) * offset_dist2
			tz = sp2.z + sin(side_angle2) * offset_dist2
		else:
			# Distant Carpathian slopes across the valley.
			var angle: float = rng.randf_range(0.0, TAU)
			var radius: float = rng.randf_range(120.0, 680.0)
			tx = _track_center.x + cos(angle) * radius
			tz = _track_center.y + sin(angle) * radius

		if _is_near_tunnel_portal(tx, tz, 18.0):
			continue

		var road_info: Vector3 = _query_nearest_road_full(tx, tz, 2)
		var near_idx: int = int(road_info.z)
		var on_tunnel_roof: bool = near_idx >= 0 and _is_tunnel_index(near_idx)
		if road_info.x < min_dist and not on_tunnel_roof:
			continue

		var ty: float = _sample_terrain_height(tx, tz) - 0.35
		# On the tunnel mountain, ensure trees sit strictly on top of the earth overburden.
		if on_tunnel_roof and ty < road_info.y + tunnel_arch_height + 2.2:
			continue
		# Keep trees below the rocky alpine peaks.
		if ty > 122.0:
			continue

		var s: float = rng.randf_range(0.68, 1.72)
		var sy: float = s * rng.randf_range(0.86, 1.28)
		var yaw: float = rng.randf_range(0.0, TAU)
		var lean_x: float = rng.randf_range(-0.048, 0.048)
		var lean_z: float = rng.randf_range(-0.048, 0.048)
		var b := Basis.from_euler(Vector3(lean_x, yaw, lean_z)).scaled(Vector3(s, sy, s))

		trunk_transforms.append(Transform3D(b, Vector3(tx, ty + 1.35 * sy, tz)))
		tier1_transforms.append(Transform3D(b, Vector3(tx, ty + 2.55 * sy, tz)))
		tier2_transforms.append(Transform3D(b, Vector3(tx, ty + 4.05 * sy, tz)))
		tier3_transforms.append(Transform3D(b, Vector3(tx, ty + 5.35 * sy, tz)))
		tier4_transforms.append(Transform3D(b, Vector3(tx, ty + 6.50 * sy, tz)))

		# Deep, natural dark Carpathian spruce needle tones with subtle olive-pine variation.
		var hue_shift: float = rng.randf_range(-0.018, 0.018)
		var val_mult: float = rng.randf_range(0.72, 1.18)
		color_low.append(Color(clampf(0.035 + hue_shift * 0.45, 0.02, 0.09) * val_mult, clampf(0.095 + hue_shift, 0.05, 0.17) * val_mult, clampf(0.050 - hue_shift * 0.2, 0.03, 0.10) * val_mult))
		color_mid.append(Color(clampf(0.048 + hue_shift * 0.45, 0.03, 0.11) * val_mult, clampf(0.125 + hue_shift, 0.07, 0.21) * val_mult, clampf(0.064 - hue_shift * 0.2, 0.04, 0.12) * val_mult))
		color_top.append(Color(clampf(0.062 + hue_shift * 0.35, 0.04, 0.13) * val_mult, clampf(0.152 + hue_shift, 0.09, 0.24) * val_mult, clampf(0.078 - hue_shift * 0.2, 0.05, 0.14) * val_mult))

	if trunk_transforms.is_empty():
		return

	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.20
	trunk_mesh.bottom_radius = 0.38
	trunk_mesh.height = 2.9
	trunk_mesh.radial_segments = 6

	var cone1 := CylinderMesh.new()
	cone1.top_radius = 0.35
	cone1.bottom_radius = 2.30
	cone1.height = 2.75
	cone1.radial_segments = 8

	var cone2 := CylinderMesh.new()
	cone2.top_radius = 0.25
	cone2.bottom_radius = 1.78
	cone2.height = 2.55
	cone2.radial_segments = 8

	var cone3 := CylinderMesh.new()
	cone3.top_radius = 0.16
	cone3.bottom_radius = 1.30
	cone3.height = 2.25
	cone3.radial_segments = 7

	var cone4 := CylinderMesh.new()
	cone4.top_radius = 0.0
	cone4.bottom_radius = 0.84
	cone4.height = 2.05
	cone4.radial_segments = 7

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.19, 0.13, 0.08)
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


func _build_alpine_shrubs() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed + 515

	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []

	var min_dist: float = road_width * 0.5 + guardrail_offset + 1.4
	var sample_count: int = _sample_points.size()
	var attempts: int = 0

	while transforms.size() < shrub_count and attempts < shrub_count * 10:
		attempts += 1
		var sp: Vector3 = _sample_points[rng.randi() % sample_count]
		var side_angle: float = rng.randf_range(0.0, TAU)
		var offset_dist: float = rng.randf_range(min_dist, 46.0)
		var sx_pos: float = sp.x + cos(side_angle) * offset_dist
		var sz_pos: float = sp.z + sin(side_angle) * offset_dist

		if _is_near_tunnel_portal(sx_pos, sz_pos, 14.0):
			continue

		var road_info: Vector3 = _query_nearest_road_full(sx_pos, sz_pos, 2)
		var near_idx: int = int(road_info.z)
		var on_tunnel_roof: bool = near_idx >= 0 and _is_tunnel_index(near_idx)
		if road_info.x < min_dist and not on_tunnel_roof:
			continue

		var sy_pos: float = _sample_terrain_height(sx_pos, sz_pos) - 0.15
		if on_tunnel_roof and sy_pos < road_info.y + tunnel_arch_height + 2.2:
			continue
		if sy_pos > 115.0:
			continue

		var s: float = rng.randf_range(0.55, 1.45)
		var sy: float = s * rng.randf_range(0.45, 0.85)
		var basis := Basis.from_euler(Vector3(rng.randf_range(-0.12, 0.12), rng.randf_range(0.0, TAU), rng.randf_range(-0.12, 0.12))).scaled(Vector3(s, sy, s))
		transforms.append(Transform3D(basis, Vector3(sx_pos, sy_pos + sy * 0.42, sz_pos)))

		var v: float = rng.randf_range(0.75, 1.18)
		colors.append(Color(0.065 * v, 0.145 * v, 0.058 * v))

	if transforms.is_empty():
		return

	var shrub_mesh := SphereMesh.new()
	shrub_mesh.radius = 0.85
	shrub_mesh.height = 1.2
	shrub_mesh.radial_segments = 6
	shrub_mesh.rings = 4

	var shrub_mat := StandardMaterial3D.new()
	shrub_mat.vertex_color_use_as_albedo = true
	shrub_mat.roughness = 0.98
	shrub_mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED

	_add_multimesh_colored("AlpineShrubs", shrub_mesh, shrub_mat, transforms, colors)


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
			var offset_dist: float = rng.randf_range(min_dist, 44.0)
			rx = sp.x + cos(side_angle) * offset_dist
			rz = sp.z + sin(side_angle) * offset_dist
		else:
			var angle: float = rng.randf_range(0.0, TAU)
			var radius: float = rng.randf_range(40.0, 480.0)
			rx = _track_center.x + cos(angle) * radius
			rz = _track_center.y + sin(angle) * radius

		if _is_near_tunnel_portal(rx, rz, 14.0):
			continue

		var road_info: Vector3 = _query_nearest_road_full(rx, rz, 2)
		var near_idx: int = int(road_info.z)
		var on_tunnel_roof: bool = near_idx >= 0 and _is_tunnel_index(near_idx)
		if road_info.x < min_dist and not on_tunnel_roof:
			continue

		var ry: float = _sample_terrain_height(rx, rz)
		if on_tunnel_roof and ry < road_info.y + tunnel_arch_height + 2.4:
			continue

		var sx: float = rng.randf_range(0.55, 2.45)
		var sy: float = sx * rng.randf_range(0.45, 0.90)
		var sz: float = sx * rng.randf_range(0.75, 1.38)
		var basis := Basis.from_euler(Vector3(rng.randf_range(-0.45, 0.45), rng.randf_range(0.0, TAU), rng.randf_range(-0.45, 0.45))).scaled(Vector3(sx, sy, sz))
		transforms.append(Transform3D(basis, Vector3(rx, ry + sy * 0.25, rz)))

		var shade: float = rng.randf_range(0.30, 0.58)
		var warm: float = rng.randf_range(-0.03, 0.04)
		colors.append(Color(shade + warm, shade + warm * 0.5, shade - warm * 0.4))

	if transforms.is_empty():
		return

	var rock_mesh := _create_rock_mesh()
	var rock_mat := StandardMaterial3D.new()
	rock_mat.vertex_color_use_as_albedo = true
	rock_mat.normal_enabled = true
	rock_mat.normal_scale = 0.72
	rock_mat.normal_texture = _create_noise_normal_texture(128, 0.14, 5.2, 808)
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
	var w: int = 512
	var h: int = 512
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)

	var grain := FastNoiseLite.new()
	grain.seed = 42
	grain.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	grain.frequency = 0.28
	grain.fractal_octaves = 3

	var wear := FastNoiseLite.new()
	wear.seed = 84
	wear.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	wear.frequency = 0.025

	var patch := FastNoiseLite.new()
	patch.seed = 131
	patch.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	patch.frequency = 0.012

	for y in range(h):
		for x in range(w):
			var u: float = float(x) / float(w)
			var g: float = grain.get_noise_2d(float(x), float(y)) * 0.036
			var wr: float = wear.get_noise_2d(float(x) * 0.45, float(y) * 0.22) * 0.024
			var pt: float = patch.get_noise_2d(float(x), float(y) * 0.5)
			var patch_darken: float = -0.024 if pt > 0.36 else 0.0
			# Subtle dark tire-track wear along each lane.
			var lane_l: float = exp(-pow((u - 0.27) / 0.11, 2.0))
			var lane_r: float = exp(-pow((u - 0.73) / 0.11, 2.0))
			var track_darken: float = (lane_l + lane_r) * 0.032
			var base: float = clampf(0.18 + g + wr + patch_darken - track_darken, 0.09, 0.32)
			var c := Color(base, base + 0.008, base + 0.018, 1.0)

			# Crisp white road edge lines
			if (x >= 16 and x <= 28) or (x >= w - 29 and x <= w - 17):
				c = Color(0.90, 0.90, 0.86, 1.0).lerp(c, 0.12)
			# Dashed warm-yellow Carpathian center line
			elif x >= w / 2 - 7 and x <= w / 2 + 6 and (y % 256) < 132:
				c = Color(0.93, 0.80, 0.28, 1.0).lerp(c, 0.10)
			img.set_pixel(x, y, c)

	var tex := ImageTexture.create_from_image(img)
	return tex


func _create_hazard_stripe_texture() -> ImageTexture:
	var w: int = 64
	var h: int = 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var band: int = ((x + y) / 16) % 2
			img.set_pixel(x, y, Color(0.86, 0.16, 0.12) if band == 0 else Color(0.94, 0.93, 0.90))
	return ImageTexture.create_from_image(img)


func _create_chevron_sign_texture() -> ImageTexture:
	var w: int = 128
	var h: int = 96
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var border: bool = x < 5 or x >= w - 5 or y < 5 or y >= h - 5
			var v_dist: float = absf(float(y) - float(h) * 0.5)
			var chev_x: float = float(x) + v_dist * 0.72
			var stripe: bool = int(floor(chev_x / 24.0)) % 2 == 0
			if border:
				img.set_pixel(x, y, Color(0.10, 0.10, 0.11))
			elif stripe:
				img.set_pixel(x, y, Color(0.96, 0.80, 0.12))
			else:
				img.set_pixel(x, y, Color(0.11, 0.11, 0.12))
	return ImageTexture.create_from_image(img)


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
