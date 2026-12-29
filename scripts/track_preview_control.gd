extends Control
class_name TrackPreviewControl
## Top-down vector preview of the Carpathian serpentine track with tunnel segment,
## start/finish marker, and a subtle animated dot gliding along the circuit.

# Mirrors the control points of TrackGenerator._create_default_carpathian_curve() (XZ plane).
const CARPATHIAN_POINTS_XZ: Array[Vector2] = [
	Vector2(0, 0),
	Vector2(0, 95),
	Vector2(22, 195),
	Vector2(95, 258),
	Vector2(195, 275),
	Vector2(295, 235),
	Vector2(335, 150),
	Vector2(285, 82),
	Vector2(215, 98),
	Vector2(165, 48),
	Vector2(195, -28),
	Vector2(275, -72),
	Vector2(330, -155),
	Vector2(305, -255),
	Vector2(210, -315),
	Vector2(95, -295),
	Vector2(38, -225),
	Vector2(-28, -245),
	Vector2(-115, -290),
	Vector2(-205, -248),
	Vector2(-225, -145),
	Vector2(-165, -68),
	Vector2(-75, -68),
	Vector2(-18, -36),
]

var tunnel_start_ratio: float = 0.14
var tunnel_end_ratio: float = 0.21

var _baked_points: PackedVector2Array = PackedVector2Array()
var _anim_t: float = 0.0


func _ready() -> void:
	_build_smoothed_loop()
	set_process(true)


func set_tunnel_range(start_r: float, end_r: float) -> void:
	tunnel_start_ratio = start_r
	tunnel_end_ratio = end_r
	queue_redraw()


func _process(delta: float) -> void:
	_anim_t = fmod(_anim_t + delta * 0.085, 1.0)
	queue_redraw()


func _build_smoothed_loop() -> void:
	_baked_points.clear()
	var n: int = CARPATHIAN_POINTS_XZ.size()
	var sub_steps: int = 8
	for i in range(n):
		var p0: Vector2 = CARPATHIAN_POINTS_XZ[(i - 1 + n) % n]
		var p1: Vector2 = CARPATHIAN_POINTS_XZ[i]
		var p2: Vector2 = CARPATHIAN_POINTS_XZ[(i + 1) % n]
		var p3: Vector2 = CARPATHIAN_POINTS_XZ[(i + 2) % n]
		for s in range(sub_steps):
			var t: float = float(s) / float(sub_steps)
			var pt: Vector2 = _catmull_rom(p0, p1, p2, p3, t)
			_baked_points.append(pt)


static func _catmull_rom(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2: float = t * t
	var t3: float = t2 * t
	return 0.5 * (
		(2.0 * p1)
		+ (-p0 + p2) * t
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
	)


func _draw() -> void:
	if _baked_points.size() < 4:
		return

	var min_p := Vector2(INF, INF)
	var max_p := Vector2(-INF, -INF)
	for p in _baked_points:
		min_p.x = minf(min_p.x, p.x)
		min_p.y = minf(min_p.y, p.y)
		max_p.x = maxf(max_p.x, p.x)
		max_p.y = maxf(max_p.y, p.y)

	var span: Vector2 = max_p - min_p
	var pad: float = 18.0
	var avail: Vector2 = Vector2(maxf(20.0, size.x - pad * 2.0), maxf(20.0, size.y - pad * 2.0))
	var scale_f: float = minf(avail.x / maxf(1.0, span.x), avail.y / maxf(1.0, span.y))
	var draw_size: Vector2 = span * scale_f
	var offset: Vector2 = (size - draw_size) * 0.5 - min_p * scale_f

	var screen_pts := PackedVector2Array()
	for p in _baked_points:
		# Flip Z slightly so north/south reads intuitively on screen
		screen_pts.append(Vector2(p.x * scale_f + offset.x, p.y * scale_f + offset.y))
	screen_pts.append(screen_pts[0])

	# Subtle background crosshairs
	var grid_col := Color(0.75, 0.82, 0.90, 0.08)
	draw_line(Vector2(size.x * 0.5, 6.0), Vector2(size.x * 0.5, size.y - 6.0), grid_col, 1.0)
	draw_line(Vector2(6.0, size.y * 0.5), Vector2(size.x - 6.0, size.y * 0.5), grid_col, 1.0)

	# Outer dark road outline + inner asphalt ribbon
	draw_polyline(screen_pts, Color(0.04, 0.06, 0.08, 0.9), 9.0, true)
	draw_polyline(screen_pts, Color(0.72, 0.78, 0.84, 0.88), 4.6, true)

	# Highlight tunnel section in warm amber
	var count: int = _baked_points.size()
	var t_start: int = int(floor(tunnel_start_ratio * float(count)))
	var t_end: int = int(floor(tunnel_end_ratio * float(count)))
	var tunnel_pts := PackedVector2Array()
	for idx in range(t_start, mini(t_end + 1, count)):
		tunnel_pts.append(screen_pts[idx])
	if tunnel_pts.size() >= 2:
		draw_polyline(tunnel_pts, Color(0.98, 0.64, 0.16, 0.95), 7.0, true)
		var font: Font = get_theme_default_font()
		if font != null:
			var mid_pt: Vector2 = tunnel_pts[tunnel_pts.size() / 2]
			draw_string(font, mid_pt + Vector2(-20.0, 16.0), "Туннель", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.98, 0.76, 0.34, 0.95))

	# Start/Finish green-gold marker
	var start_pt: Vector2 = screen_pts[0]
	draw_circle(start_pt, 6.0, Color(0.08, 0.10, 0.12, 0.95))
	draw_circle(start_pt, 4.2, Color(0.45, 0.92, 0.58, 1.0))

	# Animated preview dot gliding around the circuit
	var anim_idx: int = int(floor(_anim_t * float(count))) % count
	var dot_pt: Vector2 = screen_pts[anim_idx]
	draw_circle(dot_pt, 5.2, Color(0.97, 0.85, 0.36, 0.38))
	draw_circle(dot_pt, 2.8, Color(0.98, 0.38, 0.28, 1.0))
