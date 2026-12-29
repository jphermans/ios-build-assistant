extends Control
## OrbTap — a small Godot 4 game example (GDScript 2.0, no external assets).
##
## Tap the glowing orbs before they fade. Each tap adds points; consecutive taps
## build a combo. Three expired orbs cost a heart; the round lasts 30 seconds.
## Everything is drawn with CanvasItem primitives so the project stays tiny and
## compiles on the Godot 4 mobile renderer.

const GAME_DURATION := 30.0
const START_LIVES := 3
const ORB_LIFETIME := 1.55
const ORB_LIFETIME_MIN := 1.05
const SPAWN_START := 0.88
const SPAWN_MIN := 0.48
const SAVE_PATH := "user://orbtap.cfg"

const BG_TOP := Color("#0b1222")
const BG_BOTTOM := Color("#141f38")
const TEXT_MAIN := Color("#f8fafc")
const TEXT_SOFT := Color("#9fb0cc")
const ACCENT := Color("#38bdf8")
const HEART := Color("#fb7185")
const GOOD := Color("#34d399")
const ORB_COLORS: Array[Color] = [
	Color("#38bdf8"),
	Color("#a78bfa"),
	Color("#34d399"),
	Color("#fbbf24"),
	Color("#fb7185"),
]

class Orb:
	var pos := Vector2.ZERO
	var radius := 40.0
	var age := 0.0
	var lifetime := 1.4
	var color := Color.WHITE

class Flash:
	var pos := Vector2.ZERO
	var color := Color.WHITE
	var age := 0.0
	var lifetime := 0.45
	var label := ""

var state := "ready"
var score := 0
var best_score := 0
var combo := 0
var best_combo := 0
var lives := START_LIVES
var time_left := GAME_DURATION
var orbs: Array[Orb] = []
var flashes: Array[Flash] = []
var spawn_timer := 0.0
var elapsed := 0.0
var pulse := 0.0
var safe_top := 62.0
var safe_bottom := 44.0
var safe_left := 20.0
var safe_right := 20.0
var new_best := false
var font: Font
var last_tap_ms := -1000
var star_points: Array[Vector2] = []


func _ready() -> void:
	font = ThemeDB.fallback_font
	mouse_filter = Control.MOUSE_FILTER_STOP
	_load_best()
	_build_stars()
	_update_safe_area()
	resized.connect(_on_resized)
	queue_redraw()


func _on_resized() -> void:
	_update_safe_area()
	queue_redraw()


func _update_safe_area() -> void:
	var window_size := DisplayServer.window_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if safe.size.x <= 0 or window_size.x <= 0 or window_size.y <= 0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var scale_x := size.x / float(window_size.x)
	var scale_y := size.y / float(window_size.y)
	safe_left = max(20.0, float(safe.position.x) * scale_x)
	safe_top = max(54.0, float(safe.position.y) * scale_y)
	var right_px := window_size.x - safe.position.x - safe.size.x
	var bottom_px := window_size.y - safe.position.y - safe.size.y
	safe_right = max(20.0, float(right_px) * scale_x)
	safe_bottom = max(34.0, float(bottom_px) * scale_y)


func _build_stars() -> void:
	star_points.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261229
	for _i in range(46):
		star_points.append(Vector2(rng.randf(), rng.randf()))


func _load_best() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK:
		best_score = int(cfg.get_value("score", "best", 0))


func _save_best() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("score", "best", best_score)
	cfg.save(SAVE_PATH)


func _start_game() -> void:
	state = "playing"
	score = 0
	combo = 0
	best_combo = 0
	lives = START_LIVES
	time_left = GAME_DURATION
	elapsed = 0.0
	spawn_timer = 0.35
	new_best = false
	orbs.clear()
	flashes.clear()
	_spawn_orb()
	queue_redraw()


func _game_over() -> void:
	state = "over"
	if score > best_score:
		best_score = score
		new_best = true
		_save_best()
	orbs.clear()
	queue_redraw()


func _process(delta: float) -> void:
	pulse += delta
	for flash in flashes:
		flash.age += delta
	flashes = flashes.filter(func(f: Flash) -> bool: return f.age < f.lifetime)
	if state == "playing":
		elapsed += delta
		time_left = max(0.0, time_left - delta)
		spawn_timer -= delta
		if spawn_timer <= 0.0:
			_spawn_orb()
			var t := clampf(elapsed / GAME_DURATION, 0.0, 1.0)
			spawn_timer = lerpf(SPAWN_START, SPAWN_MIN, t) * randf_range(0.85, 1.15)
		var kept: Array[Orb] = []
		for orb in orbs:
			orb.age += delta
			if orb.age >= orb.lifetime:
				combo = 0
				lives -= 1
				var miss := Flash.new()
				miss.pos = orb.pos
				miss.color = HEART
				miss.label = "miss"
				miss.lifetime = 0.5
				flashes.append(miss)
				if lives <= 0:
					_game_over()
					return
			else:
				kept.append(orb)
		orbs = kept
		if state == "playing" and time_left <= 0.0:
			_game_over()
	if state != "over":
		queue_redraw()
	else:
		queue_redraw()


func _spawn_orb() -> void:
	if orbs.size() >= 5:
		return
	var margin := 58.0
	var top := safe_top + 122.0
	var bottom := size.y - safe_bottom - 96.0
	var left := safe_left + margin * 0.4
	var right := size.x - safe_right - margin * 0.4
	var orb := Orb.new()
	var min_dist := 86.0
	for _attempt in range(14):
		orb.pos = Vector2(randf_range(left, max(left + 1.0, right)), randf_range(top, max(top + 1.0, bottom)))
		var ok := true
		for other in orbs:
			if orb.pos.distance_to(other.pos) < min_dist:
				ok = false
				break
		if ok:
			break
	var t := clampf(elapsed / GAME_DURATION, 0.0, 1.0)
	orb.radius = randf_range(40.0, 49.0)
	orb.lifetime = lerpf(ORB_LIFETIME, ORB_LIFETIME_MIN, t)
	orb.color = ORB_COLORS[randi() % ORB_COLORS.size()]
	orb.age = 0.0
	orbs.append(orb)


func _tap(pos: Vector2) -> void:
	var now := Time.get_ticks_msec()
	if now - last_tap_ms < 70:
		return
	last_tap_ms = now
	if state == "ready" or state == "over":
		_start_game()
		return
	var hit_index := -1
	for i in range(orbs.size() - 1, -1, -1):
		if pos.distance_to(orbs[i].pos) <= orbs[i].radius + 10.0:
			hit_index = i
			break
	if hit_index >= 0:
		var orb := orbs[hit_index]
		orbs.remove_at(hit_index)
		combo += 1
		best_combo = maxi(best_combo, combo)
		var gained := 10 + mini(combo - 1, 8) * 2
		score += gained
		var flash := Flash.new()
		flash.pos = orb.pos
		flash.color = orb.color
		flash.label = "+%d" % gained
		flashes.append(flash)
		if OS.has_feature("mobile"):
			Input.vibrate_handheld(18)
	else:
		combo = 0
		var miss := Flash.new()
		miss.pos = pos
		miss.color = Color(1, 1, 1, 0.7)
		miss.lifetime = 0.3
		flashes.append(miss)
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed:
		_tap((event as InputEventScreenTouch).position)
		accept_event()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_tap((event as InputEventMouseButton).position)
		accept_event()


func _draw() -> void:
	_draw_background()
	if state == "ready":
		_draw_ready()
		return
	if state == "over":
		_draw_playing_ambient()
		_draw_game_over()
		return
	_draw_hud()
	_draw_orbs()
	_draw_flashes()


func _draw_background() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG_BOTTOM, true)
	var bands := 18
	for i in range(bands):
		var t := float(i) / float(bands - 1)
		var color := BG_TOP.lerp(BG_BOTTOM, t)
		var band_height := size.y / float(bands) + 1.0
		draw_rect(Rect2(0.0, float(i) * band_height, size.x, band_height), color, true)
	for star in star_points:
		var p := Vector2(star.x * size.x, star.y * size.y * 0.72)
		var twinkle := 0.22 + 0.28 * absf(sin(pulse * 0.7 + star.x * 19.0 + star.y * 11.0))
		draw_circle(p, 1.3, Color(0.75, 0.86, 1.0, twinkle))
	draw_circle(Vector2(size.x * 0.5, size.y * 0.92), size.x * 0.62, Color(0.14, 0.32, 0.58, 0.22))
	draw_circle(Vector2(size.x * 0.18, size.y * 0.2), size.x * 0.42, Color(0.22, 0.16, 0.5, 0.18))


func _draw_ambient_orb(cx: float, cy: float, radius: float, tint: Color, speed: float) -> void:
	var bob := sin(pulse * speed) * 8.0
	var center := Vector2(cx, cy + bob)
	draw_circle(center, radius * 1.35, Color(tint.r, tint.g, tint.b, 0.10))
	draw_circle(center, radius, Color(tint.r, tint.g, tint.b, 0.20))
	draw_arc(center, radius + 10.0, 0.0, TAU, 48, Color(tint.r, tint.g, tint.b, 0.42), 2.0, true)
	draw_circle(center - Vector2(radius * 0.28, radius * 0.3), radius * 0.22, Color(1, 1, 1, 0.35))


func _draw_playing_ambient() -> void:
	_draw_ambient_orb(size.x * 0.26, size.y * 0.34, 54.0, ORB_COLORS[0], 1.3)
	_draw_ambient_orb(size.x * 0.76, size.y * 0.55, 44.0, ORB_COLORS[1], 1.7)


func _draw_ready() -> void:
	_draw_ambient_orb(size.x * 0.79, size.y * 0.23, 54.0, ORB_COLORS[0], 1.2)
	_draw_ambient_orb(size.x * 0.16, size.y * 0.46, 42.0, ORB_COLORS[1], 1.7)
	_draw_ambient_orb(size.x * 0.84, size.y * 0.64, 32.0, ORB_COLORS[2], 2.1)
	_text_centered("ORBTAP", safe_top + 118.0, 46, TEXT_MAIN)
	_text_centered("Tap the glowing orbs before they fade.", safe_top + 152.0, 16, TEXT_SOFT)
	_text_centered("Chain taps for a combo. Three misses end the run.", safe_top + 176.0, 13, TEXT_SOFT)
	var card := Rect2(safe_left + 26.0, size.y * 0.56, size.x - safe_left - safe_right - 52.0, 168.0)
	draw_rect(card, Color(1, 1, 1, 0.06), true)
	draw_rect(card, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.32), false, 2.0)
	_text_in_rect("30 SECONDS", card.position.y + 34.0, card.size.x, card.position.x, 12, ACCENT)
	_text_in_rect("Score as much as you can", card.position.y + 62.0, card.size.x, card.position.x, 19, TEXT_MAIN)
	var start_alpha := 0.75 + 0.25 * sin(pulse * 3.2)
	var pill := Rect2(card.position.x + 38.0, card.position.y + 94.0, card.size.x - 76.0, 48.0)
	draw_rect(pill, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.26 * start_alpha), true)
	draw_rect(pill, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.85), false, 2.0)
	_text_in_rect("TAP TO START", pill.position.y + 32.0, pill.size.x, pill.position.x, 18, TEXT_MAIN)
	if best_score > 0:
		_text_centered("Best  %d" % best_score, safe_top + 44.0, 15, TEXT_SOFT)
	_text_centered("Built with Godot 4", size.y - safe_bottom - 18.0, 12, Color(0.62, 0.72, 0.88, 0.75))


func _draw_hud() -> void:
	var top := safe_top + 10.0
	var card_h := 92.0
	var panel := Rect2(safe_left, top, size.x - safe_left - safe_right, card_h)
	draw_rect(panel, Color(0.04, 0.07, 0.14, 0.55), true)
	draw_rect(panel, Color(1, 1, 1, 0.10), false, 1.0)
	# Timer ring sits behind the timer text.
	var ring_center := Vector2(panel.position.x + panel.size.x * 0.5, panel.position.y + 54.0)
	draw_arc(ring_center, 34.0, -PI * 0.5, -PI * 0.5 + TAU * (maxf(time_left, 0.0) / GAME_DURATION), 64, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.60), 3.0, true)
	# Score (left)
	draw_string(font, Vector2(panel.position.x + 24.0, panel.position.y + 24.0), "SCORE", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, TEXT_SOFT)
	draw_string(font, Vector2(panel.position.x + 24.0, panel.position.y + 60.0), "%d" % score, HORIZONTAL_ALIGNMENT_LEFT, -1, 34, TEXT_MAIN)
	if combo > 1:
		var combo_text := "COMBO x%d" % combo
		draw_string(font, Vector2(panel.position.x + 24.0, panel.position.y + 80.0), combo_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, GOOD)
	# Timer (centre)
	var time_text := "%.1f" % time_left
	var time_color := TEXT_MAIN if time_left > 8.0 else HEART
	draw_string(font, Vector2(panel.position.x, panel.position.y + 30.0), "TIME", HORIZONTAL_ALIGNMENT_CENTER, panel.size.x, 11, TEXT_SOFT)
	draw_string(font, Vector2(panel.position.x, panel.position.y + 63.0), time_text, HORIZONTAL_ALIGNMENT_CENTER, panel.size.x, 26, time_color)
	# Lives (right)
	draw_string(font, Vector2(panel.position.x, panel.position.y + 24.0), "LIVES", HORIZONTAL_ALIGNMENT_RIGHT, panel.size.x - 24.0, 12, TEXT_SOFT)
	for i in range(START_LIVES):
		var center := Vector2(panel.position.x + panel.size.x - 34.0 - float(i) * 26.0, panel.position.y + 52.0)
		var alive := i < lives
		var heart_color := HEART if alive else Color(1, 1, 1, 0.18)
		draw_circle(center, 9.0, heart_color)
		draw_circle(center, 5.0, Color(1, 1, 1, 0.22) if alive else Color(1, 1, 1, 0.05))
	# Best (bottom right under hearts)
	draw_string(font, Vector2(panel.position.x, panel.position.y + 80.0), "BEST %d" % maxi(best_score, score), HORIZONTAL_ALIGNMENT_RIGHT, panel.size.x - 24.0, 11, TEXT_SOFT)


func _draw_orbs() -> void:
	for orb in orbs:
		var remaining := clampf(1.0 - orb.age / orb.lifetime, 0.0, 1.0)
		var life_scale := 0.82 + 0.18 * remaining
		var radius := orb.radius * life_scale
		var pop := clampf(orb.age / 0.12, 0.0, 1.0)
		radius *= pop
		var c := orb.color
		draw_circle(orb.pos, radius * 1.5, Color(c.r, c.g, c.b, 0.12))
		draw_circle(orb.pos, radius * 1.16, Color(c.r, c.g, c.b, 0.22))
		draw_circle(orb.pos, radius, Color(c.r, c.g, c.b, 0.92))
		draw_arc(orb.pos, radius + 7.0, 0.0, TAU * remaining, 48, Color(c.r, c.g, c.b, 0.75), 3.0, true)
		draw_circle(orb.pos - Vector2(radius * 0.3, radius * 0.32), radius * 0.26, Color(1, 1, 1, 0.45))
		draw_circle(orb.pos, radius * 0.32, Color(1, 1, 1, 0.18))


func _draw_flashes() -> void:
	for flash in flashes:
		var t := clampf(flash.age / flash.lifetime, 0.0, 1.0)
		var alpha := 1.0 - t
		var radius := lerpf(26.0, 78.0, t)
		var c := flash.color
		draw_arc(flash.pos, radius, 0.0, TAU, 48, Color(c.r, c.g, c.b, alpha * 0.9), 4.0, true)
		if not flash.label.is_empty():
			var rise := lerpf(0.0, 34.0, t)
			draw_string(font, flash.pos + Vector2(-50.0, -28.0 - rise), flash.label, HORIZONTAL_ALIGNMENT_CENTER, 100.0, 20, Color(1, 1, 1, alpha))


func _draw_game_over() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.035, 0.07, 0.62), true)
	var panel_w := size.x - safe_left - safe_right - 36.0
	var panel := Rect2(safe_left + 18.0, size.y * 0.27, panel_w, 396.0)
	draw_rect(panel, Color(0.06, 0.10, 0.19, 0.94), true)
	draw_rect(panel, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.35), false, 2.0)
	_text_in_rect("TIME'S UP" if time_left <= 0.0 else "GAME OVER", panel.position.y + 54.0, panel.size.x, panel.position.x, 28, TEXT_MAIN)
	_text_in_rect("FINAL SCORE", panel.position.y + 96.0, panel.size.x, panel.position.x, 12, TEXT_SOFT)
	_text_in_rect("%d" % score, panel.position.y + 156.0, panel.size.x, panel.position.x, 58, ACCENT)
	if new_best:
		_text_in_rect("NEW BEST!", panel.position.y + 190.0, panel.size.x, panel.position.x, 16, GOOD)
	else:
		_text_in_rect("Best %d" % best_score, panel.position.y + 190.0, panel.size.x, panel.position.x, 15, TEXT_SOFT)
	_text_in_rect("Best combo  x%d" % best_combo, panel.position.y + 236.0, panel.size.x, panel.position.x, 15, TEXT_SOFT)
	var pill := Rect2(panel.position.x + 42.0, panel.position.y + 286.0, panel.size.x - 84.0, 52.0)
	draw_rect(pill, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.74), true)
	_text_in_rect("TAP TO PLAY AGAIN", pill.position.y + 34.0, pill.size.x, pill.position.x, 18, Color(0.03, 0.06, 0.12, 1))


func _text_centered(text: String, y: float, font_size: int, color: Color) -> void:
	draw_string(font, Vector2(0.0, y), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, font_size, color)


func _text_in_rect(text: String, y: float, width: float, x: float, font_size: int, color: Color) -> void:
	draw_string(font, Vector2(x, y), text, HORIZONTAL_ALIGNMENT_CENTER, width, font_size, color)
