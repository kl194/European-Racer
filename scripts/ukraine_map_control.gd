extends Control
class_name UkraineMapControl
## Interactive stylized vector map of Ukraine within its 1991 borders (including Crimea).
## Highlights Ivano-Frankivsk Oblast and renders pulsing mission pins.

signal mission_selected(mission_id: String)

# Normalized contour of Ukraine (1991 international borders), mapped inside [0..1] x [0..1].
# Origin (0,0) = top-left (NW), (1,1) = bottom-right (SE).
const UKRAINE_1991_BORDER: PackedVector2Array = [
	# Volyn & northern Polissya (Poland -> Belarus border)
	Vector2(0.08, 0.24),
	Vector2(0.11, 0.15),
	Vector2(0.18, 0.14),
	Vector2(0.28, 0.15),
	Vector2(0.37, 0.16),
	Vector2(0.45, 0.13),
	Vector2(0.51, 0.11),
	# Chernihiv & Sumy (northern & NE border with Russia)
	Vector2(0.56, 0.08),
	Vector2(0.62, 0.12),
	Vector2(0.65, 0.19),
	Vector2(0.71, 0.23),
	Vector2(0.78, 0.25),
	# Kharkiv & Luhansk (eastern border with Russia)
	Vector2(0.84, 0.28),
	Vector2(0.90, 0.31),
	Vector2(0.95, 0.38),
	Vector2(0.94, 0.48),
	Vector2(0.91, 0.54),
	# Donetsk & Azov coast
	Vector2(0.87, 0.59),
	Vector2(0.81, 0.62),
	Vector2(0.74, 0.64),
	Vector2(0.69, 0.67),
	Vector2(0.66, 0.72),
	# Perekop & Crimean peninsula (1991 borders)
	Vector2(0.60, 0.73),
	Vector2(0.64, 0.76),
	Vector2(0.71, 0.79),
	Vector2(0.75, 0.82), # Kerch Strait
	Vector2(0.70, 0.87),
	Vector2(0.63, 0.91), # Southern coast (Yalta / Sevastopol)
	Vector2(0.56, 0.89),
	Vector2(0.53, 0.83),
	Vector2(0.55, 0.78), # Tarkhankut
	Vector2(0.58, 0.74),
	# Kherson, Mykolaiv & Odesa Black Sea coast
	Vector2(0.52, 0.72),
	Vector2(0.47, 0.70),
	Vector2(0.42, 0.68),
	Vector2(0.37, 0.71),
	Vector2(0.33, 0.76),
	Vector2(0.28, 0.82), # Budjak / Danube delta
	Vector2(0.25, 0.79),
	Vector2(0.29, 0.72),
	# Moldova & Romania border
	Vector2(0.31, 0.65),
	Vector2(0.28, 0.59),
	Vector2(0.25, 0.55),
	Vector2(0.21, 0.58), # Chernivtsi (Bukovyna)
	Vector2(0.16, 0.61), # Ivano-Frankivsk southern Carpathian ridge
	Vector2(0.10, 0.60), # Zakarpattia
	Vector2(0.05, 0.55),
	Vector2(0.06, 0.48),
	Vector2(0.09, 0.43), # Lviv western border
	Vector2(0.10, 0.34),
]

# Highlighted approximate polygon for Ivano-Frankivsk Oblast (western Carpathians).
const IVANO_FRANKIVSK_POLY: PackedVector2Array = [
	Vector2(0.135, 0.47),
	Vector2(0.195, 0.455),
	Vector2(0.220, 0.515),
	Vector2(0.210, 0.575),
	Vector2(0.160, 0.605),
	Vector2(0.130, 0.555),
	Vector2(0.125, 0.505),
]

# Decorative subtle reference cities (not clickable missions).
const REF_CITIES: Array[Dictionary] = [
	{"name": "Киев", "pos": Vector2(0.455, 0.285)},
	{"name": "Львов", "pos": Vector2(0.135, 0.405)},
	{"name": "Одесса", "pos": Vector2(0.385, 0.695)},
	{"name": "Харьков", "pos": Vector2(0.765, 0.320)},
	{"name": "Днепр", "pos": Vector2(0.655, 0.475)},
	{"name": "Симферополь", "pos": Vector2(0.625, 0.840)},
]

# Decorative tiny Carpathian mountain peak chevrons near western Ukraine.
const CARPATHIAN_PEAKS: Array[Vector2] = [
	Vector2(0.12, 0.54),
	Vector2(0.145, 0.575),
	Vector2(0.175, 0.585),
	Vector2(0.11, 0.505),
	Vector2(0.155, 0.535),
]

var missions: Array[Dictionary] = []
var selected_mission_id: String = ""
var _hovered_mission_id: String = ""
var _pulse_time: float = 0.0
var _map_rect := Rect2()


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_process(true)


func set_missions(mission_list: Array[Dictionary], active_id: String) -> void:
	missions = mission_list
	selected_mission_id = active_id
	queue_redraw()


func _process(delta: float) -> void:
	_pulse_time += delta
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		var new_hover: String = _find_mission_at(mm.position)
		if new_hover != _hovered_mission_id:
			_hovered_mission_id = new_hover
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not _hovered_mission_id.is_empty() else Control.CURSOR_ARROW
			queue_redraw()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			var clicked: String = _find_mission_at(mb.position)
			if not clicked.is_empty():
				selected_mission_id = clicked
				mission_selected.emit(clicked)
				queue_redraw()


func _find_mission_at(local_pos: Vector2) -> String:
	for m in missions:
		var pin_pos: Vector2 = _norm_to_screen(m["map_pos"])
		if local_pos.distance_to(pin_pos) <= 28.0:
			return str(m["id"])
	return ""


func _compute_map_rect() -> Rect2:
	var pad_x: float = 28.0
	var pad_top: float = 24.0
	var pad_bottom: float = 34.0
	var avail_w: float = maxf(64.0, size.x - pad_x * 2.0)
	var avail_h: float = maxf(64.0, size.y - pad_top - pad_bottom)
	# Approximate Ukraine visual aspect ratio (~1.42 : 1)
	var target_aspect: float = 1.42
	var w: float = avail_w
	var h: float = w / target_aspect
	if h > avail_h:
		h = avail_h
		w = h * target_aspect
	var ox: float = (size.x - w) * 0.5
	var oy: float = pad_top + (avail_h - h) * 0.5
	return Rect2(Vector2(ox, oy), Vector2(w, h))


func _norm_to_screen(p: Vector2) -> Vector2:
	return _map_rect.position + Vector2(p.x * _map_rect.size.x, p.y * _map_rect.size.y)


func _draw() -> void:
	_map_rect = _compute_map_rect()
	var font: Font = get_theme_default_font()

	# Subtle coordinate grid backdrop
	var grid_col := Color(0.55, 0.72, 0.88, 0.08)
	var step: float = 48.0
	var gx: float = step
	while gx < size.x:
		draw_line(Vector2(gx, 0.0), Vector2(gx, size.y), grid_col, 1.0)
		gx += step
	var gy: float = step
	while gy < size.y:
		draw_line(Vector2(0.0, gy), Vector2(size.x, gy), grid_col, 1.0)
		gy += step

	# Soft sea wash in the south (Black Sea & Sea of Azov)
	var sea_center: Vector2 = _norm_to_screen(Vector2(0.54, 0.86))
	draw_circle(sea_center, _map_rect.size.x * 0.30, Color(0.10, 0.25, 0.42, 0.22))
	var azov_center: Vector2 = _norm_to_screen(Vector2(0.77, 0.72))
	draw_circle(azov_center, _map_rect.size.x * 0.13, Color(0.10, 0.25, 0.42, 0.20))

	if font != null:
		draw_string(font, _norm_to_screen(Vector2(0.36, 0.90)), "Чёрное море", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.52, 0.72, 0.90, 0.42))
		draw_string(font, _norm_to_screen(Vector2(0.72, 0.72)), "Азовское море", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.52, 0.72, 0.90, 0.38))

	# Convert Ukraine 1991 polygon to screen space
	var poly := PackedVector2Array()
	var shadow_poly := PackedVector2Array()
	for pt in UKRAINE_1991_BORDER:
		var sp: Vector2 = _norm_to_screen(pt)
		poly.append(sp)
		shadow_poly.append(sp + Vector2(3.0, 5.0))

	# Subtle drop shadow and country silhouette
	draw_colored_polygon(shadow_poly, Color(0.0, 0.0, 0.0, 0.32))
	draw_colored_polygon(poly, Color(0.15, 0.23, 0.32, 0.92))

	# Highlighted Ivano-Frankivsk Oblast region
	var if_poly := PackedVector2Array()
	for pt in IVANO_FRANKIVSK_POLY:
		if_poly.append(_norm_to_screen(pt))
	draw_colored_polygon(if_poly, Color(0.95, 0.78, 0.24, 0.28))
	var if_outline := PackedVector2Array()
	for pt in if_poly:
		if_outline.append(pt)
	if_outline.append(if_poly[0])
	draw_polyline(if_outline, Color(0.97, 0.85, 0.36, 0.72), 1.6, true)

	# Stylized Dnieper River line across central Ukraine
	var dnieper := PackedVector2Array([
		_norm_to_screen(Vector2(0.45, 0.14)),
		_norm_to_screen(Vector2(0.455, 0.285)),
		_norm_to_screen(Vector2(0.52, 0.39)),
		_norm_to_screen(Vector2(0.62, 0.45)),
		_norm_to_screen(Vector2(0.66, 0.54)),
		_norm_to_screen(Vector2(0.60, 0.62)),
		_norm_to_screen(Vector2(0.50, 0.68)),
	])
	draw_polyline(dnieper, Color(0.32, 0.58, 0.82, 0.42), 2.2, true)

	# Subtle Carpathian mountain chevrons
	for pk in CARPATHIAN_PEAKS:
		var cp: Vector2 = _norm_to_screen(pk)
		var peak_pts := PackedVector2Array([
			cp + Vector2(-7.0, 5.0),
			cp + Vector2(0.0, -5.0),
			cp + Vector2(7.0, 5.0),
		])
		draw_polyline(peak_pts, Color(0.88, 0.82, 0.66, 0.52), 1.5, true)

	# Crisp outer 1991 Ukraine border (gold/amber accent)
	var border_loop := PackedVector2Array()
	for pt in poly:
		border_loop.append(pt)
	border_loop.append(poly[0])
	draw_polyline(border_loop, Color(0.96, 0.83, 0.32, 0.90), 2.4, true)

	# Reference city dots & labels
	for city in REF_CITIES:
		var cpos: Vector2 = _norm_to_screen(city["pos"])
		draw_circle(cpos, 2.8, Color(0.82, 0.88, 0.95, 0.65))
		if font != null:
			draw_string(font, cpos + Vector2(6.0, 4.0), str(city["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.78, 0.84, 0.90, 0.72))

	# Small Crimea label
	if font != null:
		draw_string(font, _norm_to_screen(Vector2(0.59, 0.80)), "АР Крым", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.84, 0.88, 0.94, 0.62))
		# Small compass indicator in top-right of the map
		var comp := Vector2(size.x - 36.0, 34.0)
		draw_circle(comp, 14.0, Color(0.08, 0.12, 0.17, 0.72))
		draw_arc(comp, 14.0, 0.0, TAU, 24, Color(0.85, 0.88, 0.92, 0.35), 1.2)
		draw_line(comp + Vector2(0.0, 8.0), comp + Vector2(0.0, -8.0), Color(0.97, 0.85, 0.36, 0.9), 1.8)
		draw_string(font, comp + Vector2(-4.0, -18.0), "С", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.97, 0.85, 0.36, 0.9))

	# Draw interactive mission pins
	for m in missions:
		var m_id: String = str(m["id"])
		var is_selected: bool = (m_id == selected_mission_id)
		var is_hover: bool = (m_id == _hovered_mission_id)
		var p: Vector2 = _norm_to_screen(m["map_pos"])

		# Pulsing beacon ring
		var pulse: float = fmod(_pulse_time * 0.9, 1.0)
		var ring_r: float = 9.0 + pulse * 18.0
		var ring_a: float = (1.0 - pulse) * (0.78 if is_selected else 0.45)
		draw_arc(p, ring_r, 0.0, TAU, 28, Color(0.98, 0.82, 0.28, ring_a), 2.0)

		# Pin halo and core dot
		var core_r: float = 8.0 if (is_selected or is_hover) else 6.5
		draw_circle(p, core_r + 3.0, Color(0.06, 0.08, 0.10, 0.85))
		draw_circle(p, core_r, Color(0.92, 0.28, 0.20, 1.0) if is_selected else Color(0.97, 0.85, 0.36, 1.0))
		draw_circle(p, 3.0, Color(1.0, 0.98, 0.92, 1.0))

		# Callout tag pointing from Ivano-Frankivsk pin
		if font != null:
			var tag_pos: Vector2 = p + Vector2(16.0, -18.0)
			var tag_text: String = "%s" % str(m["region"])
			var text_w: float = font.get_string_size(tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
			var tag_rect := Rect2(tag_pos - Vector2(7.0, 15.0), Vector2(text_w + 14.0, 22.0))
			draw_line(p + Vector2(6.0, -5.0), tag_rect.position + Vector2(0.0, tag_rect.size.y * 0.5), Color(0.97, 0.85, 0.36, 0.82), 1.4)
			draw_rect(tag_rect, Color(0.07, 0.10, 0.14, 0.90), true)
			draw_rect(tag_rect, Color(0.97, 0.85, 0.36, 0.80), false, 1.2)
			draw_string(font, tag_pos, tag_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.98, 0.90, 0.52, 1.0))

	# Bottom border caption
	if font != null:
		draw_string(
			font,
			Vector2(14.0, size.y - 12.0),
			"Схематическая карта Украины (границы 1991 г.)  •  Кликните по маркеру региона",
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			11,
			Color(0.72, 0.78, 0.84, 0.70)
		)
