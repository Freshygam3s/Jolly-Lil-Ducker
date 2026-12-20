class_name BuyMenu
extends Control
## Radial buy menu. B opens and closes it. Point with the mouse and click to buy, or
## press the number in a segment. Esc and right click close it too. It stays open
## after buying, and you can keep walking while it's open (but not look or shoot).
##
## Every weapon with a price gets a segment, so new weapons show up by themselves.
## The last segment shows how close you are to getting a random snow globe for kills.
## Prices are at the top of weapon_manager.gd, money settings are in player.gd.

@export var outer_radius := 265.0
@export var inner_radius := 100.0
## Space between two segments, in pixels.
@export var gap := 8.0
@export var icon_size := 120.0
## How far the mouse has to move to point at a segment.
@export var dead_zone := 18.0

@export_group("Colors")
@export var backdrop := Color(0.02, 0.05, 0.1, 0.45)
@export var segment_color := Color(0.06, 0.1, 0.18, 0.85)
@export var hover_color := Color(0.2, 0.42, 0.62, 0.95)
@export var price_color := Color(0.55, 0.95, 0.6)
@export var refused_color := Color(1.0, 0.35, 0.35)

const SNOWGLOBE := -1 # in _items: not a weapon, but the random reward
const POINTER_RANGE := 90.0

var _player: Player
var _weapons: WeaponManager
var _items: Array[int] = [] # which weapon each segment sells, clockwise from the top
var _icons: Array[Texture2D] = []
var _pointer := Vector2.ZERO # from the middle of the wheel
var _hovered := -1
var _flash := {} # segment -> [color, strength 1..0]
var _message := ""
var _message_left := 0.0


func setup(player: Player) -> void:
	_player = player
	_weapons = player.weapons
	var globe: WeaponData
	for i in _weapons.weapons.size():
		if _weapons.weapons[i].price > 0:
			_items.append(i)
			_icons.append(_make_icon(_weapons.weapons[i]))
		if _weapons.weapons[i].random_reward and globe == null:
			globe = _weapons.weapons[i]
	if globe:
		_items.append(SNOWGLOBE)
		_icons.append(_make_icon(globe))
	player.health.died.connect(close)
	hide()


func open() -> void:
	if visible or _player == null or _player.dead or _items.is_empty():
		return
	_weapons.stop_attack()
	_pointer = Vector2.ZERO
	_hovered = -1
	_message_left = 0.0
	_flash.clear()
	show()


func close() -> void:
	hide()


## _input runs before everyone's _unhandled_input, so whatever is marked as handled
## here doesn't turn the camera, throw or switch weapons.
func _input(event: InputEvent) -> void:
	if _player == null:
		return
	var key := event as InputEventKey
	if key and key.pressed and not key.echo and key.keycode == KEY_B:
		if visible:
			close()
		elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			open()
		get_viewport().set_input_as_handled()
		return
	if not visible:
		return

	if event is InputEventMouseMotion:
		_pointer = (_pointer + event.relative).limit_length(POINTER_RANGE)
		_hovered = _segment_at(_pointer)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_LEFT and _hovered >= 0:
			_buy(_hovered)
		elif event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
			close()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
	elif key and key.pressed and key.keycode >= KEY_1 and key.keycode <= KEY_9:
		var segment: int = key.keycode - KEY_1
		if not key.echo and segment < _items.size():
			_buy(segment)
		get_viewport().set_input_as_handled()


func _buy(segment: int) -> void:
	var index := _items[segment]
	var problem := ""
	if index == SNOWGLOBE:
		_refuse(segment, "Not for sale")
		return
	var weapon := _weapons.weapons[index]
	if not _weapons.needs_refill(index):
		problem = "Already full"
	elif _player.money < weapon.price:
		problem = "Not enough money"
	elif not _weapons.refill(index):
		problem = "Your hands are busy"
	else:
		_player.money -= weapon.price
	if problem != "":
		_refuse(segment, problem)
		return
	_flash[segment] = [price_color, 1.0]
	_message = "Bought!"
	_message_left = 1.2


func _refuse(segment: int, reason: String) -> void:
	_flash[segment] = [refused_color, 1.0]
	_message = reason
	_message_left = 1.2


func _process(delta: float) -> void:
	if not visible:
		return
	_message_left -= delta
	for segment: int in _flash:
		_flash[segment][1] = move_toward(_flash[segment][1], 0.0, delta / 0.35)
	queue_redraw()


# ---------------------------------------------------------------- drawing

func _arc() -> float:
	return TAU / _items.size()


func _segment_at(offset: Vector2) -> int:
	if offset.length() < dead_zone:
		return -1
	# 0 = straight up, going clockwise; the first segment is centered at the top
	var angle := fposmod(offset.angle() + PI * 0.5 + _arc() * 0.5, TAU)
	return mini(int(angle / _arc()), _items.size() - 1)


func _draw() -> void:
	if _items.is_empty():
		return
	draw_rect(Rect2(Vector2.ZERO, size), backdrop)
	var middle := size * 0.5
	for i in _items.size():
		_draw_segment(i, middle)
	_draw_middle(middle)
	if _hovered >= 0 or _pointer.length() > 1.0:
		draw_circle(middle + _pointer, 5.0, Color(0, 0, 0, 0.5), true, -1.0, true)
		draw_circle(middle + _pointer, 4.0, Color.WHITE, true, -1.0, true)


func _draw_segment(i: int, middle: Vector2) -> void:
	var index := _items[i]
	var hovered := i == _hovered
	var direction := Vector2.UP.rotated(_arc() * i)

	var color := hover_color if hovered else segment_color
	if _flash.has(i):
		color = color.lerp(Color(_flash[i][0], 0.95), _flash[i][1] * 0.7)
	var outer := outer_radius + (10.0 if hovered else 0.0)
	var shape := _segment_shape(middle, direction.angle(), outer)
	draw_colored_polygon(shape, color)
	shape.append(shape[0])
	draw_polyline(shape, Color(1, 1, 1, 0.9 if hovered else 0.2), 2.0 if hovered else 1.5, true)

	# icon with the name and price below it
	var center := middle + direction * (inner_radius + outer) * 0.5
	var icon_at := center + Vector2(0.0, -24.0)
	var icon_rect := Rect2(icon_at - Vector2.ONE * icon_size * 0.5, Vector2.ONE * icon_size)
	if index == SNOWGLOBE:
		draw_texture_rect(_icons[i], icon_rect, false, Color(1, 1, 1, 0.45))
		_text(icon_at, "?", 56, Color.WHITE) # you don't know which one you'll get
		_text(center + Vector2(0.0, 42.0), "Snowglobe", 17, Color.WHITE)
		_text(center + Vector2(0.0, 64.0), "%d / %d kills" % [_weapons.globe_kills, _weapons.globe_goal], 16, Color(1, 1, 1, 0.85))
		return

	var weapon := _weapons.weapons[index]
	var full := not _weapons.needs_refill(index)
	var affordable := _player.money >= weapon.price
	var fade := 1.0 if affordable and not full else 0.45
	draw_texture_rect(_icons[i], icon_rect, false, Color(1, 1, 1, fade))
	var title := "%d  %s" % [i + 1, weapon.display_name]
	var title_size := 17
	while title_size > 10 and _text_width(title, title_size) > (outer_radius - inner_radius) * 0.82: # long names
		title_size -= 1
	_text(center + Vector2(0.0, 42.0), title, title_size, Color(1, 1, 1, maxf(fade, 0.7)))
	if full:
		_text(center + Vector2(0.0, 64.0), "Full", 16, Color(1, 1, 1, 0.6))
	else:
		_text(center + Vector2(0.0, 64.0), "$%d" % weapon.price, 18, price_color if affordable else refused_color)


func _draw_middle(middle: Vector2) -> void:
	draw_circle(middle, inner_radius - gap, segment_color, true, -1.0, true)
	_text(middle + Vector2(0.0, -34.0), "$%d" % _player.money, 26, price_color)
	if _message_left > 0.0:
		_text(middle + Vector2(0.0, 8.0), _message, 16, price_color if _message == "Bought!" else refused_color)
	elif _hovered >= 0:
		var index := _items[_hovered]
		var description := "A random one,\nearned with kills" if index == SNOWGLOBE else _weapons.weapons[index].description
		var lines := description.split("\n")
		for i in lines.size():
			_text(middle + Vector2(0.0, 0.0 + i * 19.0), lines[i], 14, Color.WHITE)
	else:
		_text(middle + Vector2(0.0, 4.0), "Pick something", 15, Color(1, 1, 1, 0.8))
	_text(middle + Vector2(0.0, 62.0), "B  close", 12, Color(1, 1, 1, 0.5))


## The edges run parallel to their neighbours, so the gap is equally wide everywhere.
func _segment_shape(middle: Vector2, angle: float, outer: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for side in 2:
		var radius := outer if side == 0 else inner_radius
		var half := _arc() * 0.5 - asin(gap * 0.5 / radius)
		for step in 33:
			var t := step / 32.0 if side == 0 else 1.0 - step / 32.0
			points.append(middle + Vector2.from_angle(angle + lerpf(-half, half, t)) * radius)
	return points


func _text(at: Vector2, text: String, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var from := at + Vector2(-_text_width(text, font_size) * 0.5, font_size * 0.35)
	draw_string_outline(font, from, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 4, Color(0, 0, 0, 0.5 * color.a))
	draw_string(font, from, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _text_width(text: String, font_size: int) -> float:
	return get_theme_default_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x


## A picture of the weapon's own model, taken once when the game starts.
func _make_icon(weapon: WeaponData) -> Texture2D:
	var view := SubViewport.new()
	view.size = Vector2i(256, 256)
	view.own_world_3d = true
	view.transparent_bg = true
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(view)

	var model := weapon.model.instantiate() as Node3D
	model.rotation_degrees = weapon.icon_rotation_degrees
	view.add_child(model)
	var box := AABB()
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var part := mesh.global_transform * mesh.get_aabb()
		box = part if box.size == Vector3.ZERO else box.merge(part)

	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = maxf(box.size.x, box.size.y) * 1.05
	camera.position = box.get_center() + Vector3(0.0, 0.0, box.size.z + 1.0)
	camera.far = box.size.z * 2.0 + 2.0
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0, 0, 0, 0)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.8, 0.88, 1.0)
	environment.ambient_light_energy = 0.7
	camera.environment = environment
	view.add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40.0, -30.0, 0.0)
	view.add_child(light)
	return view.get_texture()
