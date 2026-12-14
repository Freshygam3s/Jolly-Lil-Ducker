extends CharacterBody3D

@export_group("Movement")
@export var move_speed := 5.0
@export var jump_velocity := 3.0

@export_group("Camera")
@export var mouse_sensitivity := 0.003
@export var min_pitch_deg := -89.0
@export var max_pitch_deg := 89.0

@export_group("Animations")
@export var anim_player: AnimationPlayer
@export var idle_anim := &""
@export var walk_anim := &""
@export var jump_anim := &""

# Add this property to your MultiplayerSynchronizer so other players see your animations
@export var synced_anim: StringName = &""

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")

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
	else:
		# Remote player: leave mesh visible, disable their camera & input on our client
		if camera:
			camera.current = false
		set_process_unhandled_input(false)

func _hide_local_mesh_keep_shadow() -> void:
	for node in find_children("*", "MeshInstance3D", true, false):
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
	if is_multiplayer_authority():
		if not is_on_floor():
			velocity.y -= _gravity * delta

		if (Input.is_action_just_pressed("ui_accept") or Input.is_key_pressed(KEY_SPACE)) and is_on_floor():
			velocity.y = jump_velocity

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

		var direction := (transform.basis * Vector3(input_dir.x, 0.0, input_dir.y)).normalized()

		if direction != Vector3.ZERO:
			velocity.x = direction.x * move_speed
			velocity.z = direction.z * move_speed
		else:
			velocity.x = move_toward(velocity.x, 0.0, move_speed)
			velocity.z = move_toward(velocity.z, 0.0, move_speed)

		move_and_slide()
		_pick_animation(direction)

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
