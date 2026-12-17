class_name Player
extends CharacterBody3D

signal money_changed(amount: int)
signal team_changed

## Interpolation: the other ducks are shown a little in the past, so most updates arrive
## in time and they move smoothly in between. How far, in seconds, depends on how bad the
## connection is.
const SMOOTHING_MIN := 0.02
const SMOOTHING_MAX := 0.4
## The part of the updates that should arrive in time. Higher = smoother but further in
## the past. The late ones are covered by prediction.
const ON_TIME := 0.6
## Prediction: when an update is late, a duck keeps going the way it went, for at most
## this many seconds. If that was wrong, it glides to the right place.
const PREDICTION_MAX := 0.15
## A duck that moves further than this between two updates has teleported.
const TELEPORT_DISTANCE := 3.0

## Every team has its own duck. The models need the same size and animation names.
enum Team { MALLARDS, WHITE_DUCKS }
const TEAM_NAMES: Array[String] = ["Mallards", "White Ducks"]
const TEAM_MODELS: Array[PackedScene] = [
	preload("res://Assets/Models/lowpoly_duck_animated.glb"),
	preload("res://Models/White_duck.glb"),
]
## Can you hurt your own team?
const FRIENDLY_FIRE := false

const HUD_SCENE := preload("res://hud.tscn")

@export_group("Movement")
@export var move_speed := 4.0
@export var max_bhop_speed := 10.0
@export var ground_accel := 15.0
@export var air_accel := 18.0
@export var jump_velocity := 3.0

@export_group("Camera")
@export var mouse_sensitivity := 0.003
@export var min_pitch_deg := -89.0
@export var max_pitch_deg := 89.0

@export_group("Health")
## Seconds between dying and coming back.
@export var respawn_delay := 3.0
## Falling below this height kills you (the map has edges).
@export var kill_height := -20.0

@export_group("Money")
## Only you know how much you have, it isn't sent to the other players.
@export var start_money := 800
@export var max_money := 16000
## What you get for killing somebody.
@export var kill_reward := 300

@export_group("Animations")
@export var anim_player: AnimationPlayer
@export var idle_anim := &""
@export var walk_anim := &""
@export var jump_anim := &""

# The MultiplayerSynchronizer in Player.tscn sends these two to the other players.
@export var synced_anim: StringName = &""
# Where the duck is and where it looks: [time, x, y, z, yaw, pitch, 1 if dead].
# Only its owner sets this, everybody else follows it in _follow_owner().
@export var net_move := PackedFloat32Array():
	set(value):
		net_move = value
		if is_inside_tree() and not is_multiplayer_authority():
			_receive_move(value)

var player_name := "Duck"
## The host decides this, see game.gd.
var team := Team.MALLARDS:
	set(value):
		if value == team:
			return
		team = value
		if is_node_ready():
			_apply_team()
		team_changed.emit()
## Who killed us last, "" if it was nobody.
var killer_name := ""
var dead := false:
	set(value):
		dead = value
		if is_node_ready():
			_apply_dead()

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var weapons: WeaponManager = $Head/Camera3D/Hand
@onready var health: Health = $Health
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var money := 0:
	set(value):
		money = clampi(value, 0, max_money)
		money_changed.emit(money)
var _spawn: Transform3D
var _slow := 1.0
var _slow_until := 0.0
var _updates: Array[PackedFloat32Array] = [] # of net_move, oldest first
var _clock_offset := 0.0 # our clock minus the owner's clock
var _smoothing := 0.1
var _shown_offset := 0.0 # follows _clock_offset + _smoothing gradually, so nothing jumps
var _correction := Vector3.ZERO # what's left of the latest wrong prediction
var _last_attacker: Node # who the latest damage came from, null for falling off the map

func _enter_tree() -> void:
	# Standard MultiplayerSpawner convention: node name equals peer ID
	if name.is_valid_int():
		set_multiplayer_authority(name.to_int())

func _ready() -> void:
	_apply_team()
	if is_multiplayer_authority():
		# Local player: activate camera and lock mouse
		if camera:
			camera.current = true
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

		_spawn = global_transform
		health.died.connect(_on_died)
		money = start_money
		var hud: Hud = HUD_SCENE.instantiate()
		add_child(hud)
		hud.setup(self)
	else:
		# Remote player: disable their camera & input on our client
		if camera:
			camera.current = false
		set_process_unhandled_input(false)
		# The physics engine moves the hitbox of a character one step too late, so shots
		# at a moving duck would miss. A static one is always exactly where you see it.
		PhysicsServer3D.body_set_mode(get_rid(), PhysicsServer3D.BODY_MODE_STATIC)

# Puts the team's duck in place of the one that's there now
func _apply_team() -> void:
	var model := TEAM_MODELS[team]
	var old: Node = $Visuals
	if old.scene_file_path != model.resource_path:
		var duck := model.instantiate()
		var index := old.get_index()
		remove_child(old)
		old.queue_free()
		duck.name = "Visuals"
		add_child(duck)
		move_child(duck, index)
		anim_player = null
	_find_animations()
	if is_multiplayer_authority():
		_hide_local_mesh_keep_shadow()
	_apply_dead()

func _find_animations() -> void:
	if anim_player == null:
		var players := find_children("*", "AnimationPlayer", true, false)
		if players.size() > 0:
			anim_player = players[0]

	if anim_player:
		var clips := anim_player.get_animation_list()
		if idle_anim == &"":
			idle_anim = _find_clip(clips, ["idle", "stand", "breath"])
		if walk_anim == &"":
			walk_anim = _find_clip(clips, ["walk", "run", "move", "waddle"])
		if jump_anim == &"":
			jump_anim = _find_clip(clips, ["jump", "fly", "flap", "fall", "air"])

# Is `target` a teammate of `attacker` that can't be hurt by them?
static func is_safe(target: Node, attacker: Node) -> bool:
	return not FRIENDLY_FIRE and target is Player and attacker is Player \
		and target != attacker and target.team == attacker.team

func _hide_local_mesh_keep_shadow() -> void:
	for node in find_children("*", "MeshInstance3D", true, false):
		if camera and camera.is_ancestor_of(node):
			continue # leave the held weapon visible
		if node is MeshInstance3D:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY

func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		if head:
			head.rotation.x = clampf(
				head.rotation.x - event.relative.y * mouse_sensitivity,
				deg_to_rad(min_pitch_deg),
				deg_to_rad(max_pitch_deg)
			)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _process(delta: float) -> void:
	if not is_multiplayer_authority():
		_follow_owner(delta)

func _physics_process(delta: float) -> void:
	if is_multiplayer_authority() and not dead:
		if not is_on_floor():
			velocity.y -= _gravity * delta

		var jumped := false
		if (Input.is_action_just_pressed("ui_accept") or Input.is_key_pressed(KEY_SPACE)) and is_on_floor():
			velocity.y = jump_velocity
			jumped = true

		var input_x := Input.get_axis("ui_left", "ui_right")
		var input_z := Input.get_axis("ui_up", "ui_down")
		if Input.is_key_pressed(KEY_A):
			input_x -= 1.0
		if Input.is_key_pressed(KEY_D):
			input_x += 1.0
		if Input.is_key_pressed(KEY_W):
			input_z -= 1.0
		if Input.is_key_pressed(KEY_S):
			input_z += 1.0
		var input_dir := Vector2(clampf(input_x, -1.0, 1.0), clampf(input_z, -1.0, 1.0))
		var wish_dir := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()
		var speed := move_speed
		if is_slowed():
			speed *= _slow

		if is_on_floor() and not jumped:
			# Ground friction applies only when you stay on the floor instead of chaining a hop
			velocity.x = move_toward(velocity.x, wish_dir.x * speed, ground_accel * delta)
			velocity.z = move_toward(velocity.z, wish_dir.z * speed, ground_accel * delta)
		elif wish_dir != Vector3.ZERO:
			# Air-strafe acceleration preserves momentum and builds speed when turning into strafes
			var current_speed := Vector2(velocity.x, velocity.z).dot(Vector2(wish_dir.x, wish_dir.z))
			var add_speed := clampf(speed - current_speed, 0.0, air_accel * delta)
			velocity.x += wish_dir.x * add_speed
			velocity.z += wish_dir.z * add_speed

		var horiz_vel := Vector2(velocity.x, velocity.z)
		if horiz_vel.length() > max_bhop_speed:
			horiz_vel = horiz_vel.normalized() * max_bhop_speed
			velocity.x = horiz_vel.x
			velocity.z = horiz_vel.y

		move_and_slide()
		_pick_animation(wish_dir)

		if global_position.y < kill_height:
			take_damage(health.current)

	if is_multiplayer_authority():
		var at := global_position
		net_move = PackedFloat32Array([Time.get_ticks_msec() / 1000.0, at.x, at.y, at.z,
			rotation.y, head.rotation.x, 1.0 if dead else 0.0])
	_apply_animation()

func _receive_move(update: PackedFloat32Array) -> void:
	if update.size() != 7 or (not _updates.is_empty() and update[0] <= _updates[-1][0]):
		return
	# the update that got here fastest tells best how far apart the clocks are
	var offset := Time.get_ticks_msec() / 1000.0 - update[0]
	if _updates.is_empty():
		_clock_offset = offset
		_shown_offset = offset + _smoothing
	elif offset < _clock_offset:
		_clock_offset = offset
	else:
		_clock_offset = lerpf(_clock_offset, offset, 0.001) # clocks drift apart a little
	# this settles where ON_TIME of the updates need less than _smoothing
	var late := offset - _clock_offset + SMOOTHING_MIN > _smoothing
	_smoothing = clampf(_smoothing + (ON_TIME if late else ON_TIME - 1.0) * 0.01, SMOOTHING_MIN, SMOOTHING_MAX)

	if _updates.is_empty():
		_updates.append(update)
		return
	# if the duck was being predicted, this may say it's somewhere else
	var before := _position_at(_shown_time())
	_updates.append(update)
	_correction += before - _position_at(_shown_time())
	if _correction.length() > TELEPORT_DISTANCE:
		_correction = Vector3.ZERO

func _shown_time() -> float:
	return Time.get_ticks_msec() / 1000.0 - _shown_offset

# Where the owner was at a moment on their clock, going by _updates.
func _position_at(time: float) -> Vector3:
	var i := _updates.size() - 1
	while i > 0 and _updates[i][0] > time:
		i -= 1
	# i is the latest update before `time`. Go towards the next one, or if there is none
	# yet, on in the same direction as before
	var predict := i == _updates.size() - 1
	var from := _updates[maxi(i - 1, 0)] if predict else _updates[i]
	var to := _updates[i] if predict else _updates[i + 1]
	var start := Vector3(from[1], from[2], from[3])
	var end := Vector3(to[1], to[2], to[3])
	if to[0] <= from[0] or from[6] != to[6] or start.distance_to(end) > TELEPORT_DISTANCE:
		return end if predict else start
	if not predict:
		return start.lerp(end, clampf((time - from[0]) / (to[0] - from[0]), 0.0, 1.0))
	var speed := (end - start) / (to[0] - from[0])
	speed.y = 0.0 # or it would sink into the ground when landing
	return end + speed * clampf(time - to[0], 0.0, PREDICTION_MAX)

# Shows another player's duck where it was a moment ago.
func _follow_owner(delta: float) -> void:
	if _updates.is_empty():
		return
	_shown_offset = move_toward(_shown_offset, _clock_offset + _smoothing, delta * 0.2)
	_correction *= exp(-delta * 12.0)
	var time := _shown_time()
	# keep one update from before `time`, and one more to predict with
	while _updates.size() > 2 and _updates[2][0] <= time:
		_updates.pop_front()
	global_position = _position_at(time) + _correction

	var i := 1 if _updates.size() > 1 and _updates[1][0] <= time else 0
	var from := _updates[i]
	var to := _updates[mini(i + 1, _updates.size() - 1)]
	var t := 0.0
	if to[0] > from[0] and from[6] == to[6]:
		t = clampf((time - from[0]) / (to[0] - from[0]), 0.0, 1.0)
	rotation.y = lerp_angle(from[4], to[4], t)
	head.rotation.x = lerpf(from[5], to[5], t)
	if dead != (from[6] > 0.5):
		dead = from[6] > 0.5

func _pick_animation(direction: Vector3) -> void:
	var target := idle_anim
	if not is_on_floor() and jump_anim != &"":
		target = jump_anim
	elif direction != Vector3.ZERO and walk_anim != &"":
		target = walk_anim
	synced_anim = target

func _apply_animation() -> void:
	if anim_player and synced_anim != &"" and anim_player.has_animation(synced_anim):
		if anim_player.current_animation != synced_anim:
			anim_player.play(synced_anim)

func _find_clip(clips: PackedStringArray, keywords: Array[String]) -> StringName:
	for kw in keywords:
		for clip in clips:
			if kw in clip.to_lower():
				return StringName(clip)
	return StringName(clips[0]) if clips.size() > 0 else &""

# Called by IceField on every peer, so only the owner of this player applies it.
func apply_ice(damage: float, slow: float, seconds: float, attacker: Node = null) -> void:
	if not is_multiplayer_authority() or dead or is_safe(self, attacker):
		return
	_slow = slow
	_slow_until = Time.get_ticks_msec() + seconds * 1000.0
	take_damage(damage, attacker)

# Like apply_ice: call it on every peer, only the owner of this player applies it.
func take_damage(amount: float, attacker: Node = null) -> void:
	if is_multiplayer_authority() and not is_safe(self, attacker):
		_last_attacker = attacker
		health.take_damage(amount)

func is_slowed() -> bool:
	return Time.get_ticks_msec() < _slow_until

func _on_died() -> void:
	dead = true
	weapons.set_enabled(false)
	velocity = Vector3.ZERO
	_slow_until = 0.0
	killer_name = ""
	if _last_attacker is Player and _last_attacker != self:
		killer_name = _last_attacker.player_name
		_last_attacker.rpc_got_kill.rpc_id(_last_attacker.get_multiplayer_authority())
	await get_tree().create_timer(respawn_delay).timeout
	if is_inside_tree():
		_respawn()

# The victim's game sends this to the killer's game only.
@rpc("any_peer", "call_local", "reliable")
func rpc_got_kill() -> void:
	if is_multiplayer_authority():
		money += kill_reward
		weapons.count_kill()

func _respawn() -> void:
	var game := get_tree().get_first_node_in_group("game") as Game
	global_transform = game.free_spawn_point(self) if game else _spawn
	head.rotation.x = 0.0
	reset_physics_interpolation()
	dead = false
	weapons.set_enabled(true)
	health.revive()

# Runs on every peer: a dead player is invisible and can't be bumped into
func _apply_dead() -> void:
	$Visuals.visible = not dead
	weapons.visible = not dead
	for shape in find_children("*", "CollisionShape3D", false):
		shape.set_deferred("disabled", dead)

var _fog: ColorRect
func enter_snow_cloud() -> void:
	if _fog:
		create_tween().tween_property(_fog, "color:a", 0.85, 0.4)

func exit_snow_cloud() -> void:
	if _fog:
		create_tween().tween_property(_fog, "color:a", 0.0, 0.6)
