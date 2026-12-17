class_name Player
extends CharacterBody3D

signal money_changed(amount: int)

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

# Add this property to your MultiplayerSynchronizer so other players see your animations
@export var synced_anim: StringName = &""
# Sync this one too, so a dead player disappears for everybody
@export var dead := false:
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
var _last_attacker: Node # who the latest damage came from, null for falling off the map

func _enter_tree() -> void:
	# Standard MultiplayerSpawner convention: node name equals peer ID
	if name.is_valid_int():
		set_multiplayer_authority(name.to_int())

func _ready() -> void:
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

	if is_multiplayer_authority():
		# Local player: activate camera, lock mouse, and hide own mesh (keep shadow)
		if camera:
			camera.current = true
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_hide_local_mesh_keep_shadow()

		_spawn = global_transform
		health.died.connect(_on_died)
		money = start_money
		var hud: Hud = HUD_SCENE.instantiate()
		add_child(hud)
		hud.setup(self)
	else:
		# Remote player: leave mesh visible, disable their camera & input on our client
		if camera:
			camera.current = false
		set_process_unhandled_input(false)
	_apply_dead()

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

	_apply_animation()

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
	if not is_multiplayer_authority() or dead:
		return
	_slow = slow
	_slow_until = Time.get_ticks_msec() + seconds * 1000.0
	take_damage(damage, attacker)

# Like apply_ice: call it on every peer, only the owner of this player applies it.
func take_damage(amount: float, attacker: Node = null) -> void:
	if is_multiplayer_authority():
		_last_attacker = attacker
		health.take_damage(amount)

func is_slowed() -> bool:
	return Time.get_ticks_msec() < _slow_until

func _on_died() -> void:
	dead = true
	weapons.set_enabled(false)
	velocity = Vector3.ZERO
	_slow_until = 0.0
	if _last_attacker is Player and _last_attacker != self:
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
	global_transform = _spawn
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
