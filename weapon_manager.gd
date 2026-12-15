class_name WeaponManager
extends Node3D
## First-person weapon holder (multiplayer-aware). Put this on a Node3D called
## "Hand" that is a CHILD OF YOUR CAMERA3D (Player/Head/Camera3D/Hand).
##
## Controls (set these up in Project Settings -> Input Map):
##   attack       left mouse   HOLD = charge (shake, then lift + whirlpool), RELEASE = throw
##   weapon_next  wheel down   next weapon  (cancels a charge, nothing is thrown)
##   weapon_prev  wheel up     previous weapon
##   keys 1-9 also select a weapon directly.
##
## Everybody sees the held globe, its shake and the "charged" lift (the state is
## sent to the other players). The snow inside the globe is only built for the
## player who is holding it. Throws are sent to every peer with an RPC.
##
## NOTE: other players can only see your hand where your Head/Camera3D is, so
## make sure the head's pitch (Head.rotation.x) is synced in your synchronizer.

signal weapon_changed(weapon: WeaponData)
signal ammo_changed(weapon: WeaponData)
## For non-grenade weapons you add later: connect this and do your own thing.
signal other_weapon_fired(weapon: WeaponData)

enum State { IDLE, SHAKING, THROWING }

## Settings switch for the snow inside the globe (only the holder ever sees it).
## From your settings menu: WeaponManager.snow_enabled = false. Needs Godot 4.1+.
static var snow_enabled := true

## Leave empty to get the two snow globe grenades built from the models below.
@export var weapons: Array[WeaponData] = []
@export var ice_globe: PackedScene   # Snowglobe_Snowman.glb
@export var cloud_globe: PackedScene # Snowglobe_House.glb

@export_group("Shake")
## Seconds for the shake to reach full strength.
@export var shake_ramp := 0.35
## Seconds of holding until the shaking stops and the globe is "charged".
@export var max_charge := 1.5
## Up/down travel of the shake, in metres.
@export var shake_strength := 0.03
## How far the globe lifts when it's charged, in metres (everyone can see it).
@export var charged_raise := 0.06

@export_group("Snow")
@export var flake_count := 600
## Width of one flake in model units (the whole globe is 2 wide). Smaller = finer dust.
@export var flake_size := 0.028
## How fast the whirlpool spins (radians per second).
@export var swirl_speed := 6.0
## Leave the snow lying on the bottom of the globe when it isn't being shaken.
@export var settled_snow := true

# Snow limits, in model units, relative to the glass sphere's centre (glass radius = 1).
const SNOW_FLOOR := -0.44 # just above the top of the base
const SNOW_TOP := 0.9
const SNOW_RADIUS := 0.95 # how close to the glass the flakes may get
const WALL_MARGIN := 0.97 # fraction of the width at each height they may use

var _index := -1
var _state := State.IDLE
var _held: Node3D          # pivot that holds everything
var _model: Node3D         # the .glb inside the pivot (this is what shakes / lifts)
var _model_rest := Vector3.ZERO
var _shake_t := 0.0
var _charged := false
var _raise := 0.0          # 0..1, smoothed lift
var _is_local := true
var _camera: Camera3D
var _thrower: Node

# snow animation data (one entry per flake) - only exists on the holder's machine
var _flakes: MultiMeshInstance3D
var _multimesh: MultiMesh
var _energy := 0.0 # 0 = settled, 1 = full whirlpool
var _snow_t := 0.0
var _f_angle := PackedFloat32Array()
var _f_r := PackedFloat32Array()
var _f_h0 := PackedFloat32Array()
var _f_rest := PackedFloat32Array()
var _f_phase := PackedFloat32Array()
var _f_phase2 := PackedFloat32Array()
var _f_spin := PackedFloat32Array()
var _f_dir := PackedFloat32Array()
var _f_freq := PackedFloat32Array()
var _f_amp := PackedFloat32Array()
var _f_scale := PackedFloat32Array()
var _buf := PackedFloat32Array()


func _ready() -> void:
	# find our camera and the player body by walking up the tree
	var n: Node = get_parent()
	while n:
		if _camera == null and n is Camera3D:
			_camera = n
		if _thrower == null and n is PhysicsBody3D:
			_thrower = n
		n = n.get_parent()
	_is_local = _thrower == null or _thrower.is_multiplayer_authority()

	if weapons.is_empty():
		if ice_globe:
			weapons.append(_globe_weapon("Ice Molotov", ice_globe, Grenade.Kind.ICE_MOLOTOV))
		if cloud_globe:
			weapons.append(_globe_weapon("Snow Cloud", cloud_globe, Grenade.Kind.SNOW_CLOUD))
	else:
		# resources from the editor are shared between all players: give each its own ammo
		for i in weapons.size():
			weapons[i] = weapons[i].duplicate() as WeaponData

	if not _is_local:
		# other players' hands don't read input; they just mirror what the owner sends
		set_process_unhandled_input(false)
		return
	multiplayer.peer_connected.connect(_on_peer_connected)
	equip(0)


func _globe_weapon(title: String, scene: PackedScene, kind: Grenade.Kind) -> WeaponData:
	var w := WeaponData.new()
	w.display_name = title
	w.model = scene
	w.is_grenade = true
	w.grenade_kind = kind
	w.hold_center = Grenade.GLOBE_CENTER
	w.hold_position = Vector3(0.4, -0.25, -0.5) # right hand (make X negative for left), pushed out so the whole globe shows
	w.hold_scale = 0.08
	return w


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("weapon_next"):
		equip(_index + 1)
	elif event.is_action_pressed("weapon_prev"):
		equip(_index - 1)
	elif event.is_action_pressed("attack"):
		# the click that re-captures the mouse shouldn't start a charge
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_try_start_shake()
	elif event.is_action_released("attack"):
		_release()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			var slot: int = k.keycode - KEY_1
			if slot >= 0 and slot < weapons.size():
				equip(slot)


func _process(delta: float) -> void:
	if _model == null:
		return

	# snow (holder only) runs in every state, so it can settle after you let go
	if _flakes:
		_flakes.visible = snow_enabled and (settled_snow or _energy > 0.02)
		if snow_enabled:
			_update_snow(delta)

	if _is_local and _state == State.SHAKING:
		# lost the mouse (Esc) -> cancel; lost the release event -> treat it as released
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			_cancel_shake()
			return
		if not Input.is_action_pressed("attack"):
			_release()
			return

	_update_pose(delta)


## Shake + lift of the globe. Runs for everybody (the owner and the players watching).
func _update_pose(delta: float) -> void:
	var shaking := _state == State.SHAKING
	if shaking:
		_shake_t += delta
		if _shake_t >= max_charge:
			_charged = true # held long enough: the shaking stops, the globe lifts

	var amp := 0.0
	if shaking:
		# ramps up so it doesn't snap, eases out as it reaches max charge
		amp = minf(_shake_t / shake_ramp, 1.0) * clampf((max_charge - _shake_t) / 0.2, 0.0, 1.0)

	_raise = move_toward(_raise, 1.0 if _charged else 0.0, delta / 0.15)
	_model.position = _model_rest \
		+ Vector3(
			sin(_shake_t * 41.0) * shake_strength * 0.4,
			sin(_shake_t * 33.0) * shake_strength,
			cos(_shake_t * 37.0) * shake_strength * 0.4) * amp \
		+ Vector3.UP * charged_raise * _raise
	_model.rotation_degrees = Vector3(
		sin(_shake_t * 29.0) * 8.0,
		0.0,
		cos(_shake_t * 35.0) * 8.0) * amp


func equip(i: int) -> void:
	if _state == State.THROWING or weapons.is_empty():
		return
	var idx := wrapi(i, 0, weapons.size())
	if idx == _index:
		return
	if _state == State.SHAKING:
		_cancel_shake() # switching mid-charge cancels the throw
	_index = idx
	_show_held()


func add_ammo(index: int, amount := 1) -> void:
	var w := weapons[index]
	w.ammo = mini(w.ammo + amount, w.max_ammo)
	ammo_changed.emit(w)
	if index == _index and _held == null and _state == State.IDLE:
		_show_held()


# ---------------------------------------------------------------- held model

func _clear_held() -> void:
	if _held:
		_held.visible = false
		_held.queue_free()
	_held = null
	_model = null
	_flakes = null
	_multimesh = null


## Builds the globe in the hand. Everyone gets the model; only the holder gets snow.
func _build_held(w: WeaponData) -> void:
	var pivot := Node3D.new()
	pivot.rotation_degrees = w.hold_rotation_degrees
	_model = w.model.instantiate() as Node3D
	_model.scale = Vector3.ONE * w.hold_scale
	_model_rest = -w.hold_center * w.hold_scale # recentre the model on the hand
	_model.position = _model_rest
	pivot.add_child(_model)
	_charged = false
	_raise = 0.0
	_shake_t = 0.0
	if w.is_grenade and _is_local:
		_energy = 0.0
		_snow_t = 0.0
		_flakes = _make_snow(w.hold_center)
		_model.add_child(_flakes)
	add_child(pivot)

	# raise it into view
	pivot.position = w.hold_position + Vector3(0.0, -0.5, 0.0)
	pivot.create_tween().tween_property(pivot, "position", w.hold_position, 0.25) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_held = pivot


## Local player only: show whatever is currently equipped, then tell the others.
func _show_held() -> void:
	_clear_held()
	if _index >= 0:
		var w := weapons[_index]
		weapon_changed.emit(w)
		if w.model != null and not (w.is_grenade and w.ammo <= 0):
			_build_held(w)
	_sync(true)


# ---------------------------------------------------------------- snow

## Builds the flakes: lots of tiny spheres drawn with one MultiMesh. Their
## positions are worked out every frame in _update_snow so they can never leave the glass.
func _make_snow(center: Vector3) -> MultiMeshInstance3D:
	var n := flake_count
	_f_angle.resize(n)
	_f_r.resize(n)
	_f_h0.resize(n)
	_f_rest.resize(n)
	_f_phase.resize(n)
	_f_phase2.resize(n)
	_f_spin.resize(n)
	_f_dir.resize(n)
	_f_freq.resize(n)
	_f_amp.resize(n)
	_f_scale.resize(n)
	_buf.resize(n * 12)
	for i in n:
		_f_angle[i] = randf() * TAU
		_f_r[i] = pow(randf(), 0.35) # bunched towards the glass wall
		_f_h0[i] = randf()
		_f_rest[i] = randf() * 0.03 # settled flakes pile up a little
		_f_phase[i] = randf() * TAU
		_f_phase2[i] = randf() * TAU
		_f_spin[i] = randf_range(0.3, 1.7)
		_f_dir[i] = 1.0 if randf() > 0.12 else -0.4 # a few flakes swirl the other way
		_f_freq[i] = randf_range(0.8, 2.6)
		_f_amp[i] = randf_range(0.06, 0.28)
		_f_scale[i] = randf_range(0.6, 1.3) * flake_size

	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0 # so the per-flake scale is its width
	sphere.radial_segments = 6
	sphere.rings = 3
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.96, 0.98, 1.0)
	sphere.material = mat

	_multimesh = MultiMesh.new()
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.instance_count = n
	_multimesh.mesh = sphere
	_multimesh.custom_aabb = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))

	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _multimesh
	mmi.position = center
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_update_snow(0.0) # start out settled on the bottom
	return mmi


func _update_snow(delta: float) -> void:
	if _multimesh == null:
		return
	# energy builds up fast while charging and settles slowly afterwards
	var target := 1.0 if _state == State.SHAKING else 0.0
	_energy = move_toward(_energy, target, delta / (0.6 if target > _energy else 3.0))
	_snow_t += delta
	var e := _energy * _energy * (3.0 - 2.0 * _energy) # smoothstep
	var span := SNOW_TOP - SNOW_FLOOR
	# the whole whirlpool surges and eases a little over time
	var gust := 1.0 + 0.3 * sin(_snow_t * 1.3) + 0.15 * sin(_snow_t * 3.1)

	for i in _f_angle.size():
		# whirlpool: inner flakes spin faster, each flake speeds up / slows down on its own
		var wobble := 1.0 + 0.5 * sin(_f_phase[i] * 3.0 + _snow_t * (0.8 + _f_spin[i]))
		var a := _f_angle[i] + delta * swirl_speed * e * gust * wobble \
			* _f_spin[i] * _f_dir[i] * (1.6 - _f_r[i])
		a = fposmod(a, TAU)
		_f_angle[i] = a

		# height: every flake bobs at its own pace, and they sink to the floor when settled
		var swirl_h := SNOW_FLOOR + _f_h0[i] * span \
			+ sin(_f_phase[i] + _snow_t * _f_freq[i]) * _f_amp[i] \
			+ sin(_f_phase2[i] + _snow_t * 0.37) * 0.1
		swirl_h = clampf(swirl_h, SNOW_FLOOR + 0.03, SNOW_TOP)
		var h := lerpf(SNOW_FLOOR + _f_rest[i], swirl_h, e)

		# funnel shape (narrower at the bottom) plus each flake drifting in and out
		var funnel := lerpf(0.55, 1.0, (h - SNOW_FLOOR) / span)
		var r := _f_r[i] * lerpf(1.0, funnel, e)
		r += 0.1 * sin(_f_phase2[i] * 2.0 + _snow_t * _f_freq[i] * 0.6) * e
		r = clampf(r, 0.0, 1.0)

		# never wider than the glass is at this height -> flakes can't escape
		var rmax := sqrt(maxf(SNOW_RADIUS * SNOW_RADIUS - h * h, 0.0)) * WALL_MARGIN
		var rad := r * rmax

		var s := _f_scale[i]
		var o := i * 12
		_buf[o] = s
		_buf[o + 1] = 0.0
		_buf[o + 2] = 0.0
		_buf[o + 3] = cos(a) * rad
		_buf[o + 4] = 0.0
		_buf[o + 5] = s
		_buf[o + 6] = 0.0
		_buf[o + 7] = h
		_buf[o + 8] = 0.0
		_buf[o + 9] = 0.0
		_buf[o + 10] = s
		_buf[o + 11] = sin(a) * rad
	_multimesh.buffer = _buf


# ---------------------------------------------------------------- charge + throw

func _try_start_shake() -> void:
	if _state != State.IDLE or _index < 0:
		return
	var w := weapons[_index]
	if not w.is_grenade:
		other_weapon_fired.emit(w)
		return
	if w.ammo <= 0 or _held == null:
		return
	_state = State.SHAKING
	_shake_t = 0.0
	_charged = false
	_sync(false)


func _cancel_shake() -> void:
	_state = State.IDLE
	_charged = false
	_sync(false)


func _release() -> void:
	if _state != State.SHAKING:
		return
	_throw(weapons[_index])


## Wind up, then whip forward. Used by the thrower and by everyone watching.
func _throw_anim(pivot: Node3D) -> Tween:
	var rest := pivot.position
	var t := pivot.create_tween()
	t.tween_property(pivot, "position", rest + Vector3(0.05, 0.08, 0.18), 0.14) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_property(pivot, "position", rest + Vector3(-0.05, 0.0, -0.3), 0.08) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	return t


func _throw(w: WeaponData) -> void:
	_state = State.THROWING
	_sync(false)
	var pivot := _held
	await _throw_anim(pivot).finished

	_send_throw()
	w.ammo -= 1
	ammo_changed.emit(w)
	pivot.visible = false # the globe has left your hand

	await get_tree().create_timer(w.cooldown).timeout
	_state = State.IDLE
	_charged = false
	if w.ammo > 0:
		_show_held() # pull out the next one
	else:
		_switch_to_available()


## Runs on the thrower's machine only: works out the throw, then tells everyone.
func _send_throw() -> void:
	# aim at the crosshair (not just straight out of the hand), with a little arc
	var from := global_position
	var target := _camera.global_position - _camera.global_basis.z * 30.0
	var dir := (target - from).normalized() + Vector3.UP * 0.12
	# inherit the player's movement so running throws feel right
	var extra := Vector3.ZERO
	if _thrower is CharacterBody3D:
		extra = (_thrower as CharacterBody3D).velocity
	_rpc_spawn_grenade.rpc(_index, from, dir, extra)


## Runs on EVERY peer (including the thrower), so everyone sees the grenade.
@rpc("authority", "call_local", "reliable")
func _rpc_spawn_grenade(index: int, from: Vector3, dir: Vector3, extra_velocity: Vector3) -> void:
	var w := weapons[index]
	var g := Grenade.create(w.grenade_kind, w.model)
	g.model_scale = w.hold_scale # same size as the one in the hand
	get_tree().current_scene.add_child(g)
	g.throw(from, dir, w.throw_speed, _thrower)
	g.linear_velocity += extra_velocity


func _switch_to_available() -> void:
	for i in range(1, weapons.size()):
		var idx := wrapi(_index + i, 0, weapons.size())
		var o := weapons[idx]
		if not o.is_grenade or o.ammo > 0:
			equip(idx)
			return
	_show_held() # nothing left to hold: empty hands


# ---------------------------------------------------------------- telling other players

## Owner -> everyone else: what I'm holding and what I'm doing with it.
func _sync(rebuild: bool) -> void:
	if not _is_local or not is_inside_tree() or multiplayer.get_peers().is_empty():
		return
	_rpc_sync.rpc(_index, int(_state), _held != null, rebuild)


@rpc("authority", "call_remote", "reliable")
func _rpc_sync(index: int, state: int, holding: bool, rebuild: bool) -> void:
	if _is_local:
		return
	var prev := _state
	_index = index
	_state = state as State

	if rebuild or holding != (_held != null):
		_clear_held()
		if holding and index >= 0 and index < weapons.size():
			_build_held(weapons[index])

	if _state == State.SHAKING and prev != State.SHAKING:
		_shake_t = 0.0
		_charged = false
	elif _state == State.THROWING and prev != State.THROWING and _held:
		var pivot := _held
		_throw_anim(pivot).finished.connect(func() -> void:
			if is_instance_valid(pivot):
				pivot.visible = false)
	elif _state == State.IDLE:
		_charged = false


## Someone joined after we picked something up: tell them what we're holding.
func _on_peer_connected(id: int) -> void:
	await get_tree().create_timer(1.0).timeout # give them time to spawn our player
	if is_inside_tree():
		_rpc_sync.rpc_id(id, _index, int(_state), _held != null, true)
