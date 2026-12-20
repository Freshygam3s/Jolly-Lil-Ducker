class_name Hud
extends CanvasLayer
## On-screen display for the local player. player.gd creates it and calls setup().
## Layout and colors live in hud.tscn. Every Control in there needs Mouse Filter =
## Ignore, otherwise it swallows the clicks that throw grenades.

## Below this fraction of health the bar turns red and the screen edge pulses.
@export_range(0.0, 1.0) var low_health := 0.3
@export var health_color := Color(0.36, 0.8, 0.45)
@export var low_color := Color(0.9, 0.25, 0.25)
@export var frozen_color := Color(0.4, 0.78, 1.0)
@export var hit_color := Color.WHITE
@export var team_colors: Array[Color] = [Color(0.45, 0.9, 0.55), Color.WHITE]
@export var headshot_color := Color(1.0, 0.15, 0.15)

@onready var _bar: ProgressBar = %HealthBar
@onready var _trail: ProgressBar = %HealthTrail
@onready var _health_label: Label = %HealthLabel
@onready var _hurt: TextureRect = %Hurt
@onready var _frost: TextureRect = %Frost
@onready var _crosshair: Control = %Crosshair
@onready var _hit_marker: Control = %HitMarker
@onready var _slots: VBoxContainer = %WeaponSlots
@onready var _slot_template: Control = %SlotTemplate
@onready var _money: Label = %Money
@onready var _team: Label = %Team
@onready var _buy_menu: BuyMenu = %BuyMenu
@onready var _death: Control = %DeathScreen
@onready var _death_title: Label = $Root/DeathScreen/Text/Title
@onready var _respawn_label: Label = %RespawnLabel

var _player: Player
var _weapons: WeaponManager
var _rows: Array[Control] = [] # one for every slot
var _flash := 0.0 # 1 = just got hit, fades to 0
var _trail_tween: Tween
var _death_tween: Tween
var _hit_tween: Tween
var _marker_color := Color.WHITE
var _money_tween: Tween
var _last_money := 0


## Call after add_child().
func setup(player: Player) -> void:
	_player = player
	_weapons = player.weapons

	player.health.changed.connect(_on_health_changed)
	player.health.damaged.connect(_on_damaged)
	player.health.died.connect(_on_died)
	player.health.revived.connect(_on_revived)
	_on_health_changed(player.health.current, player.health.max_health)
	_trail.value = _bar.value

	for i in _weapons.slots.size():
		var row := _slot_template.duplicate() as Control
		row.show()
		row.get_node("Row/Key").text = str(i + 1)
		row.get_node("Row/Name").text = _weapons.weapons[_weapons.slots[i][0]].display_name
		_slots.add_child(row)
		_rows.append(row)
	_weapons.weapon_changed.connect(_refresh_weapons)
	_weapons.ammo_changed.connect(_refresh_weapons)
	_weapons.weapon_earned.connect(_on_weapon_earned)
	_hit_marker.draw.connect(_draw_hit_marker)
	_weapons.hit_landed.connect(_show_hit_marker)
	_refresh_weapons(null)

	_last_money = player.money
	_money.text = "$%d" % player.money
	player.money_changed.connect(_on_money_changed)
	_buy_menu.setup(player)
	player.team_changed.connect(_show_team)
	_show_team()


func _show_team() -> void:
	_team.text = Player.TEAM_NAMES[_player.team]
	_team.modulate = team_colors[_player.team]


func _process(delta: float) -> void:
	if _player == null:
		return
	var health := _player.health
	var fraction := health.current / health.max_health
	var low := fraction <= low_health and not health.is_dead()
	var frozen := _player.is_slowed()

	_flash = move_toward(_flash, 0.0, delta / 0.5)
	var pulse := 0.0
	if low:
		pulse = 0.35 + 0.15 * sin(Time.get_ticks_msec() * 0.006)
	_hurt.modulate.a = maxf(_flash * 0.7, pulse)
	_frost.modulate.a = move_toward(_frost.modulate.a, 0.8 if frozen else 0.0, delta / 0.3)

	var color := health_color
	if low:
		color = low_color
	elif frozen:
		color = frozen_color
	_bar.self_modulate = color


func _on_health_changed(current: float, maximum: float) -> void:
	_bar.max_value = maximum
	_trail.max_value = maximum
	_bar.value = current
	_health_label.text = str(ceili(current)) # never shows 0 while you're still alive

	# the pale bar behind catches up a moment later, so you can see how much a hit took
	if _trail_tween:
		_trail_tween.kill()
	_trail_tween = create_tween()
	_trail_tween.tween_interval(0.25)
	_trail_tween.tween_property(_trail, "value", current, 0.35).set_ease(Tween.EASE_OUT)


## Flashes green when you earn something and red when you spend it.
func _on_money_changed(amount: int) -> void:
	if amount == _last_money:
		return
	_money.text = "$%d" % amount
	_money.self_modulate = health_color if amount > _last_money else low_color
	_last_money = amount
	if _money_tween:
		_money_tween.kill()
	_money_tween = create_tween()
	_money_tween.tween_property(_money, "self_modulate", Color.WHITE, 0.6)


func _on_damaged(_amount: float) -> void:
	_flash = 1.0


## Pops up around the crosshair: white for the body, red for the head.
func _show_hit_marker(headshot: bool) -> void:
	_marker_color = headshot_color if headshot else hit_color
	_hit_marker.queue_redraw()
	_hit_marker.modulate.a = 1.0
	_hit_marker.scale = Vector2.ONE * 1.5
	if _hit_tween:
		_hit_tween.kill()
	_hit_tween = create_tween()
	_hit_tween.tween_property(_hit_marker, "scale", Vector2.ONE, 0.08).set_ease(Tween.EASE_OUT)
	_hit_tween.tween_interval(0.1)
	_hit_tween.tween_property(_hit_marker, "modulate:a", 0.0, 0.15)


## Four diagonal strokes with a dark edge, so the white one shows up on snow.
func _draw_hit_marker() -> void:
	for corner: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
		var dir := corner.normalized()
		_hit_marker.draw_line(dir * 8.0, dir * 22.0, Color(0, 0, 0, 0.6), 6.0, true)
	for corner: Vector2 in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
		var dir := corner.normalized()
		_hit_marker.draw_line(dir * 9.0, dir * 21.0, _marker_color, 4.0, true)


func _refresh_weapons(_weapon: WeaponData) -> void:
	for i in _rows.size():
		var w := _weapons.weapons[_weapons.slots[i][0]]
		var ammo := _rows[i].get_node("Row/Ammo") as Label
		var uses_ammo := w.is_grenade or (w.shard_model != null and not w.sharpened)
		if uses_ammo: # shards: magazine / spare, grenades: carried / most you can carry
			ammo.text = "%d / %d" % [w.ammo, w.reserve if w.shard_model else w.max_ammo]
		elif w.sharp_model:
			ammo.text = "Sharp" if w.sharpened else "Blunt"
		else:
			ammo.text = ""
		var empty := uses_ammo and w.ammo <= 0
		if w.start_empty and w.ammo + w.reserve <= 0: # not yours yet
			ammo.text = "$%d" % w.price
			empty = false
		if w.random_reward: # all the snow globes together
			ammo.text = "%d / %d" % [_weapons.globes.size(), WeaponManager.GLOBES_MAX]
			empty = _weapons.globes.is_empty()
		ammo.modulate = low_color if empty else Color.WHITE
		_rows[i].modulate.a = 1.0 if i == _weapons.slot_of(_weapons.current_index()) else 0.5


## The weapon's row lights up green for a moment.
func _on_weapon_earned(weapon: WeaponData) -> void:
	var row := _rows[_weapons.slot_of(_weapons.weapons.find(weapon))]
	row.self_modulate = Color(1.0, 4.0, 1.5)
	var t := row.create_tween()
	t.tween_interval(0.4)
	t.tween_property(row, "self_modulate", Color.WHITE, 0.8)


func _on_died() -> void:
	_crosshair.hide()
	_hit_marker.modulate.a = 0.0
	_death_title.text = "You got ducked" if _player.killer_name == "" else "%s ducked you" % _player.killer_name
	_death.modulate.a = 0.0
	_death.show()
	if _death_tween:
		_death_tween.kill()
	_death_tween = create_tween().set_parallel(true)
	_death_tween.tween_property(_death, "modulate:a", 1.0, 0.4)
	_death_tween.tween_method(func(left: float) -> void:
		_respawn_label.text = "Respawning in %d" % ceili(left),
		_player.respawn_delay, 0.0, _player.respawn_delay)


func _on_revived() -> void:
	if _death_tween:
		_death_tween.kill()
	_death.hide()
	_crosshair.show()
	_flash = 0.0
