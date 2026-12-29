extends CanvasLayer
class_name GameHUD
## Clean racing HUD displaying speed (km/h), current lap time, best lap time,
## lap number, and compact control hints (including R to restart).

signal restart_requested

@onready var speed_label: Label = %SpeedValue
@onready var gear_label: Label = %GearValue
@onready var speed_bar: ProgressBar = %SpeedBar
@onready var current_time_label: Label = %CurrentTimeValue
@onready var best_time_label: Label = %BestTimeValue
@onready var lap_label: Label = %LapValue
@onready var restart_button: Button = %RestartButton


func _ready() -> void:
	if restart_button != null:
		restart_button.pressed.connect(func() -> void:
			restart_requested.emit()
		)
	update_lap_info(1, 0.0, -1.0)
	update_speed(0.0)
	update_gear("N")


func update_speed(speed_kmh: float) -> void:
	var clamped: float = maxf(0.0, speed_kmh)
	if speed_label != null:
		speed_label.text = "%d" % int(round(clamped))
	if speed_bar != null:
		speed_bar.value = clampf(clamped, 0.0, speed_bar.max_value)


func update_gear(gear_text: String) -> void:
	if gear_label != null:
		gear_label.text = gear_text
		if gear_text == "R":
			gear_label.add_theme_color_override("font_color", Color(0.98, 0.45, 0.40, 1.0))
		elif gear_text == "N":
			gear_label.add_theme_color_override("font_color", Color(0.82, 0.85, 0.88, 1.0))
		else:
			gear_label.add_theme_color_override("font_color", Color(0.97, 0.85, 0.36, 1.0))


func update_lap_info(lap_number: int, current_lap_time: float, best_lap_time: float) -> void:
	if lap_label != null:
		lap_label.text = "КРУГ %d" % lap_number
	if current_time_label != null:
		current_time_label.text = format_time(current_lap_time)
	if best_time_label != null:
		best_time_label.text = format_time(best_lap_time) if best_lap_time > 0.0 else "--:--.---"


static func format_time(seconds: float) -> String:
	var total_ms: int = int(floor(maxf(0.0, seconds) * 1000.0))
	var mins: int = total_ms / 60000
	var secs: int = (total_ms % 60000) / 1000
	var ms: int = total_ms % 1000
	return "%02d:%02d.%03d" % [mins, secs, ms]
