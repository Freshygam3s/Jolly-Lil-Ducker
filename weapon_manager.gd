class_name WeaponManager
extends Node3D
## First-person weapon holder (multiplayer-aware). Put this on a Node3D called
## "Hand" that is a CHILD OF YOUR CAMERA3D (Player/Head/Camera3D/Hand).
##
## Controls (set these up in Project Settings -> Input Map):
##   attack       left mouse   HOLD = charge (shake, then lift + whirlpool), RELEASE = throw
##   weap_next    wheel up     next weapon  (cancels a charge, nothing is thrown)
##   weap_prev    wheel down   previous weapon
##   keys 1-9 also select a slot directly. All snow globes share one slot, and they
##   come out in the order you got them: look at the globe to see which one it is.
##   B opens the buy menu (buy_menu.gd), which refills weapons through refill().
##   Combo: throw the ice molotov, shoot it out of the air with any weapon that
##   shoots, and icicles rain down below it.
##   Snowball launcher: hold attack. Whoever it hits is slowed down for a moment.
##   Coal launcher: arcs far and explodes, which also hurts you if you stand too close.
##   Both have to be bought, and are gone again after the last shot.
##   Candy cane: hold attack to shoot shards, R reloads (also automatic when the
##   magazine is empty). When every magazine is gone the duck bites the tip off, and
##   from then on attack stabs and right click backstabs: 150 damage from behind,
##   a normal stab from anywhere else.
##
## Everybody sees the held globe, its shake and the "charged" lift (the state is
## sent to the other players). The snow inside the globe is only built for the
## player who is holding it. Throws are sent to every peer with an RPC.
##
## NOTE: other players can only see your hand where your Head/Camera3D is, so
## make sure the head's pitch (Head.rotation.x) is synced in your synchronizer.

signal weapon_changed(weapon: WeaponData)
signal ammo_changed(weapon: WeaponData)
## Got one for killing enough others.
signal weapon_earned(weapon: WeaponData)
## One of our shards or stabs hit somebody (only on the attacker's machine).
signal hit_landed(headshot: bool)
## For non-grenade weapons you add later: connect this and do your own thing.
signal other_weapon_fired(weapon: WeaponData)

enum State { IDLE, SHAKING, THROWING, BITING, STABBING, RELOADING, BACKSTABBING }

## Settings switch for the snow inside the globe (only the holder ever sees it).
## From your settings menu: WeaponManager.snow_enabled = false. Needs Godot 4.1+.
static var snow_enabled := true

## Leave empty to get the snow globes and the candy cane built from the models below.
@export var weapons: Array[WeaponData] = []
@export var ice_globe: PackedScene   # Snowglobe_Snowman.glb
@export var cloud_globe: PackedScene # Snowglobe_House.glb
@export var candy_cane: PackedScene  # CandyCane_Normal.glb
@export var candy_cane_sharp: PackedScene # CandyCane_Sharp.glb
@export var cane_shard: PackedScene  # cane_shard.glb, what the candy cane shoots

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

# Where the duck's beak is, seen from the hand node (just below the screen for the holder).
const MOUTH := Vector3(0.0, -0.1, -0.11)
# Hand to tip of the unbitten cane, in model units.
const CANE_LENGTH := 3.2
const CANE_MAG_SIZE := 20
const CANE_MAGS := 3 # including the one that's loaded
const SNOWBALL_MAG_SIZE := 12
const SNOWBALL_MAGS := 3
const COAL_MAG_SIZE := 4
const COAL_MAGS := 3

const SNOWBALL_LAUNCHER := preload("res://Models/Snowball_Launcher.glb")
const COAL_LAUNCHER := preload("res://Models/Coal_Launcher.glb")
# Where the ammo goes in and where the smoke comes out, in model units.
const LAUNCHER_TOP := Vector3(0.0, 1.2, -0.4)
const COAL_CHIMNEY := Vector3(0.0, 1.5, -0.98)
# How far from directly behind someone still counts as behind, in degrees.
const BACKSTAB_ANGLE := 60.0

# ---- Damage of every weapon. Players have 100 health.
# It's a head hit if the name of the collision shape that was hit starts with
# "Head" (see HeadShape and BodyShape in Player.tscn).
const ICE_MOLOTOV_DAMAGE := 6.0 # per second in the ice, no head hits
const ICICLE_DAMAGE := 20.0 # each one, when the molotov is shot out of the air
const ICICLE_HEAD_DAMAGE := 30.0
const CANE_SHARD_DAMAGE := 16.0
const CANE_SHARD_HEAD_DAMAGE := 22.5
const CANE_STAB_DAMAGE := 35.0
const CANE_STAB_HEAD_DAMAGE := 52.5
const CANE_BACKSTAB_DAMAGE := 150.0 # head or body
const SNOWBALL_DAMAGE := 20.0
const SNOWBALL_HEAD_DAMAGE := 30.0
const COAL_DAMAGE := 80.0 # when the coal itself hits somebody
const COAL_HEAD_DAMAGE := 120.0
const COAL_BLAST_DAMAGE := 60.0 # right next to the explosion, a quarter of it at the edge
const COAL_BLAST_RADIUS := 2.5
# The snow cloud only hides people, so it does no damage.

# ---- Prices in the buy menu. How money is earned is set in player.gd.
const CANDY_CANE_PRICE := 1000 # a new, unbitten one with every magazine full
const SNOWBALL_LAUNCHER_PRICE := 1200 # with every magazine full, and also to fill it up again
const COAL_LAUNCHER_PRICE := 2500

# ---- The snow globes aren't for sale. You get a random one after this many kills
# (also random, somewhere from MIN to MAX).
const SNOWGLOBE_KILLS_MIN := 4
const SNOWGLOBE_KILLS_MAX := 5
const GLOBES_AT_START := 0
const GLOBES_MAX := 5 # how many you can carry, both kinds together

## Slower than the ice molotov, which uses throw_speed in weapon_data.gd.
const SNOW_CLOUD_THROW_SPEED := 28.0

## Kills since the last snow globe, and how many it takes to get the next one.
var globe_kills := 0
var globe_goal := randi_range(SNOWGLOBE_KILLS_MIN, SNOWGLOBE_KILLS_MAX)

## What the number keys and the HUD use: every entry is a list of indexes in `weapons`.
var slots: Array[Array] = []
## The snow globes you're carrying (indexes in `weapons`), the next one to throw first.
var globes: Array[int] = []

var _enabled := true
var _throw_count := 0
var _shot_count := 0
var _globe_gone := false   # thrown it, but the next one isn't out yet
var _trigger := false      # attack is being held on a weapon that shoots
var _next_shot := 0.0      # in Time.get_ticks_msec()
var _pose_tween: Tween # moves the held weapon (pulling it out, biting, stabbing)
var _nod: HeadNod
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
			weapons.append(_globe_weapon(ice_globe, Grenade.Kind.ICE_MOLOTOV))
		if cloud_globe:
			var cloud := _globe_weapon(cloud_globe, Grenade.Kind.SNOW_CLOUD)
			cloud.throw_speed = SNOW_CLOUD_THROW_SPEED
			cloud.description = "Thick snow\nto hide in"
			weapons.append(cloud)
		if candy_cane and candy_cane_sharp:
			weapons.append(_cane_weapon())
		weapons.append(_snowball_weapon())
		weapons.append(_coal_weapon())
	else:
		# resources from the editor are shared between all players: give each its own ammo
		for i in weapons.size():
			weapons[i] = weapons[i].duplicate() as WeaponData
	for w in weapons:
		w.full_reserve = w.reserve
		if w.start_empty:
			w.ammo = 0
			w.reserve = 0
	LauncherFx.warm_up()

	var globe_slot := []
	for i in weapons.size():
		if not weapons[i].random_reward:
			slots.append([i])
		else:
			if globe_slot.is_empty():
				slots.append(globe_slot)
			globe_slot.append(i)

	if not _is_local:
		# other players' hands don't read input; they just mirror what the owner sends
		set_process_unhandled_input(false)
		return
	multiplayer.peer_connected.connect(_on_peer_connected)
	for i in weapons.size():
		if weapons[i].random_reward:
			for _n in weapons[i].ammo:
				globes.append(i)
	for _n in GLOBES_AT_START:
		_add_random_globe()
	for slot in slots.size():
		if _next_in_slot(slot) >= 0:
			_equip_slot(slot)
			break


func _globe_weapon(scene: PackedScene, kind: Grenade.Kind) -> WeaponData:
	var w := WeaponData.new()
	w.display_name = "Snowglobe" # both the same on purpose: players have to learn which is which
	w.model = scene
	w.is_grenade = true
	w.grenade_kind = kind
	w.ammo = 0
	w.random_reward = true
	if kind == Grenade.Kind.ICE_MOLOTOV:
		w.damage = ICE_MOLOTOV_DAMAGE
		w.description = "Freezes the ground.\nShoot it for icicles"
	w.hold_center = Grenade.GLOBE_CENTER
	w.icon_rotation_degrees = Vector3(14.0, 0.0, 0.0)
	w.hold_position = Vector3(0.4, -0.25, -0.5) # right hand (make X negative for left), pushed out so the whole globe shows
	w.hold_scale = 0.08
	return w


func _cane_weapon() -> WeaponData:
	var w := WeaponData.new()
	w.display_name = "Candy Cane"
	w.price = CANDY_CANE_PRICE
	w.description = "A new cane with\n%d shards" % (CANE_MAG_SIZE * CANE_MAGS)
	w.model = candy_cane
	w.sharp_model = candy_cane_sharp
	w.is_grenade = false
	w.is_melee = true
	w.cooldown = 0.15
	w.damage = CANE_STAB_DAMAGE
	w.head_damage = CANE_STAB_HEAD_DAMAGE
	w.backstab_damage = CANE_BACKSTAB_DAMAGE
	w.shard_damage = CANE_SHARD_DAMAGE
	w.shard_head_damage = CANE_SHARD_HEAD_DAMAGE
	w.shard_model = cane_shard
	w.ammo = CANE_MAG_SIZE
	w.max_ammo = CANE_MAG_SIZE
	w.reserve = CANE_MAG_SIZE * (CANE_MAGS - 1)
	w.hold_scale = 0.095 # ~45 cm long
	w.icon_rotation_degrees = _aim(Vector3(-0.5, -1.0, 0.0), Vector3.BACK) # standing up, hook on top
	w.hold_position = Vector3(0.27, -0.22, -0.42)
	# the point of the straight part you hold it by; the sharp model sits 3.34 to the side
	w.hold_center = Vector3(-1.0, 0.0, 0.4)
	w.muzzle = Vector3(0.0, 0.0, CANE_LENGTH)
	w.sharp_center = w.hold_center + Vector3(3.342776, 0.0, 0.0)
	# the straight part runs along the model's +Z. Held like a gun: hook down as the handle
	w.hold_rotation_degrees = _aim(Vector3(-0.15, 0.2, -1.0), Vector3.LEFT)
	w.sharp_rotation_degrees = _aim(Vector3(-0.2, 0.45, -1.0), Vector3.LEFT)
	return w


func _snowball_weapon() -> WeaponData:
	var w := _launcher(SNOWBALL_LAUNCHER, LauncherShot.Kind.SNOWBALL, SNOWBALL_MAG_SIZE, SNOWBALL_MAGS)
	w.display_name = "Snowball Launcher"
	w.description = "Slows down\nwhoever it hits"
	w.price = SNOWBALL_LAUNCHER_PRICE
	w.shard_damage = SNOWBALL_DAMAGE
	w.shard_head_damage = SNOWBALL_HEAD_DAMAGE
	w.slow = 0.7
	w.slow_time = 1.0
	w.fire_interval = 0.35
	w.shard_speed = 50.0
	w.shot_gravity = 6.0
	w.shot_radius = 0.06
	w.kick = 1.3
	w.muzzle = Vector3(0.0, 0.0, 2.95) # the end of the barrel
	return w


func _coal_weapon() -> WeaponData:
	var w := _launcher(COAL_LAUNCHER, LauncherShot.Kind.COAL, COAL_MAG_SIZE, COAL_MAGS)
	w.display_name = "Coal Launcher"
	w.description = "Explodes.\nKeep your distance"
	w.price = COAL_LAUNCHER_PRICE
	w.shard_damage = COAL_DAMAGE
	w.shard_head_damage = COAL_HEAD_DAMAGE
	w.blast_damage = COAL_BLAST_DAMAGE
	w.blast_radius = COAL_BLAST_RADIUS
	w.fire_interval = 0.9
	w.reload_time = 1.8
	w.shard_speed = 28.0
	w.shot_gravity = 12.0
	w.shot_radius = 0.07
	w.kick = 2.5
	w.muzzle = Vector3(0.0, 0.0, 2.4)
	return w


## What the two launchers have in common.
func _launcher(model: PackedScene, kind: LauncherShot.Kind, mag_size: int, mags: int) -> WeaponData:
	var w := WeaponData.new()
	w.model = model
	w.is_grenade = false
	w.start_empty = true
	w.shot_kind = kind
	w.shard_model = LauncherFx.SNOWBALL_SCENE if kind == LauncherShot.Kind.SNOWBALL else LauncherFx.COAL_SCENE
	w.ammo = mag_size
	w.max_ammo = mag_size
	w.reserve = mag_size * (mags - 1)
	w.hold_scale = 0.1 # ~40 cm long
	w.hold_position = Vector3(0.24, -0.21, -0.42)
	w.hold_rotation_degrees = _aim(Vector3(-0.08, 0.05, -1.0)) # the barrel runs along the model's +Z
	w.icon_rotation_degrees = Vector3(12.0, 65.0, 0.0)
	return w


## Rotation (in degrees) that points a model's +Z along `direction`, with its +Y
## towards `up`. For the cane, Vector3.LEFT as `up` makes the hook hang down.
func _aim(direction: Vector3, up := Vector3.UP) -> Vector3:
	return Basis.looking_at(direction, up, true).get_euler() * (180.0 / PI)


func _unhandled_input(event: InputEvent) -> void:
	if not _enabled:
		return
	if event.is_action_pressed("weap_next"):
		_scroll(1)
	elif event.is_action_pressed("weap_prev"):
		_scroll(-1)
	elif event.is_action_pressed("attack"):
		# the click that re-captures the mouse shouldn't start a charge
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_try_start_shake()
	elif event.is_action_released("attack"):
		_release()
	elif event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed \
				and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			_backstab()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			var slot: int = k.keycode - KEY_1
			if slot >= 0 and slot < slots.size():
				_equip_slot(slot)
			elif k.keycode == KEY_R:
				_reload()


func _process(delta: float) -> void:
	if _model == null:
		return

	if _trigger:
		# keep holding through a reload and it carries on firing afterwards
		if (_state != State.IDLE and _state != State.RELOADING) \
				or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED \
				or not Input.is_action_pressed("attack"):
			_trigger = false
		elif _state == State.IDLE:
			_shoot(weapons[_index])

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


## Next or previous slot, skipping the empty ones.
func _scroll(step: int) -> void:
	for i in range(1, slots.size()):
		var slot := wrapi(slot_of(_index) + step * i, 0, slots.size())
		if _next_in_slot(slot) >= 0:
			_equip_slot(slot)
			return


func _equip_slot(slot: int) -> void:
	var next := _next_in_slot(slot)
	if next >= 0 and slot != slot_of(_index):
		equip(next)


## Which slot a weapon is in, -1 for no weapon.
func slot_of(index: int) -> int:
	for slot in slots.size():
		if index in slots[slot]:
			return slot
	return -1


## The weapon that comes out of a slot, -1 if it's empty.
func _next_in_slot(slot: int) -> int:
	var index: int = slots[slot][0]
	if weapons[index].random_reward:
		return globes[0] if not globes.is_empty() else -1
	return index if _has_any(index) else -1


func _has_any(index: int) -> bool:
	var w := weapons[index]
	return w.ammo + w.reserve > 0 if w.is_grenade or w.start_empty else true


func equip(i: int) -> void:
	if weapons.is_empty() or _state in [State.BITING, State.STABBING, State.BACKSTABBING]:
		return
	if _state == State.THROWING and not _globe_gone:
		return # still in the hand; once it's gone you can switch right away
	var idx := wrapi(i, 0, weapons.size())
	if idx == _index or not _has_any(idx):
		return
	if _state == State.SHAKING:
		_cancel_shake() # switching mid-charge cancels the throw
	_state = State.IDLE # switching mid-reload cancels the reload
	_globe_gone = false
	_trigger = false
	_index = idx
	_show_held()


func current_index() -> int:
	return _index


func current_weapon() -> WeaponData:
	return weapons[_index] if _index >= 0 else null


## Off while the player is dead: ignores input and drops a charge in progress.
func set_enabled(on: bool) -> void:
	_enabled = on
	if not on:
		stop_attack()


## Stop firing and drop a charge in progress.
func stop_attack() -> void:
	_trigger = false
	if _state == State.SHAKING:
		_cancel_shake()


func add_ammo(index: int, amount := 1) -> void:
	var w := weapons[index]
	if w.random_reward:
		amount = mini(amount, GLOBES_MAX - globes.size())
		for _n in amount:
			globes.append(index)
		w.ammo += amount
	else:
		w.ammo = mini(w.ammo + amount, w.max_ammo)
	ammo_changed.emit(w)
	if index == _index and _held == null and _state == State.IDLE:
		_show_held()


## Call after every kill. Once there are enough, you get a random snow globe (nothing
## if you can't carry any more).
func count_kill() -> void:
	globe_kills += 1
	if globe_kills < globe_goal:
		return
	globe_kills = 0
	globe_goal = randi_range(SNOWGLOBE_KILLS_MIN, SNOWGLOBE_KILLS_MAX)
	_add_random_globe()


func _add_random_globe() -> void:
	var choices: Array[int] = []
	for i in weapons.size():
		if weapons[i].random_reward:
			choices.append(i)
	if not choices.is_empty() and globes.size() < GLOBES_MAX:
		var index: int = choices.pick_random()
		add_ammo(index)
		weapon_earned.emit(weapons[index])


## Is there anything to buy for this weapon?
func needs_refill(index: int) -> bool:
	var w := weapons[index]
	return w.sharpened or w.ammo < w.max_ammo or w.reserve < w.full_reserve


## One more grenade, or a whole new weapon for the ones that shoot. Returns false if
## it's being bitten or stabbed with right now.
func refill(index: int) -> bool:
	var w := weapons[index]
	if w.is_grenade:
		add_ammo(index)
		return true
	var in_hand := index == _index
	var is_new := not _has_any(index)
	if in_hand and _state in [State.BITING, State.STABBING, State.BACKSTABBING]:
		return false
	w.sharpened = false
	w.ammo = w.max_ammo
	w.reserve = w.full_reserve
	ammo_changed.emit(w)
	if in_hand:
		_state = State.IDLE # no need to finish a reload
		_show_held()
	elif is_new:
		equip(index)
	return true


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
	pivot.rotation_degrees = _hold_rotation(w)
	_add_model(pivot, w)
	_charged = false
	_raise = 0.0
	_shake_t = 0.0
	if w.is_grenade and _is_local:
		_energy = 0.0
		_snow_t = 0.0
		_flakes = _make_snow(w.hold_center)
		_model.add_child(_flakes)
	add_child(pivot)
	if w.shot_kind == LauncherShot.Kind.COAL:
		var smoke := LauncherFx.chimney_smoke()
		smoke.position = COAL_CHIMNEY * w.hold_scale
		pivot.add_child(smoke)

	# raise it into view
	pivot.position = w.hold_position + Vector3(0.0, -0.5, 0.0)
	_pose_tween = pivot.create_tween()
	_pose_tween.tween_property(pivot, "position", w.hold_position, 0.25) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_held = pivot


func _hold_rotation(w: WeaponData) -> Vector3:
	return w.sharp_rotation_degrees if w.sharpened else w.hold_rotation_degrees


## Puts the weapon's current model in the pivot, replacing the one that was there.
func _add_model(pivot: Node3D, w: WeaponData) -> void:
	if _model and _model.get_parent() == pivot:
		_model.queue_free()
		_model.hide()
	_model = (w.sharp_model if w.sharpened else w.model).instantiate() as Node3D
	_model.scale = Vector3.ONE * w.hold_scale
	_model_rest = -(w.sharp_center if w.sharpened else w.hold_center) * w.hold_scale # recentre on the hand
	_model.position = _model_rest
	pivot.add_child(_model)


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
	if w.shard_model and not w.sharpened and w.ammo + w.reserve > 0:
		if _held == null:
			return
		if w.ammo > 0:
			_trigger = true
			_shoot(w)
		else:
			_reload() # an earlier reload was cancelled
		return
	if w.is_melee:
		if _held == null:
			return
		if w.sharp_model and not w.sharpened:
			_bite(w)
		else:
			_stab(w)
		return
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
	_throw_count += 1
	var this_throw := _throw_count
	_sync(false)
	var pivot := _held
	await _throw_anim(pivot).finished

	_send_throw()
	w.ammo -= 1
	if w.random_reward:
		globes.pop_front() # always the one in your hand
	ammo_changed.emit(w)
	pivot.visible = false # the globe has left your hand
	_globe_gone = true

	await get_tree().create_timer(w.cooldown).timeout
	if not _globe_gone or this_throw != _throw_count:
		return # already switched to something else
	_globe_gone = false
	_state = State.IDLE
	_charged = false
	var next := _next_in_slot(slot_of(_index))
	if next >= 0:
		_index = next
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
	_rpc_spawn_grenade.rpc(_index, _throw_count, from, dir, extra)


## Runs on EVERY peer (including the thrower), so everyone sees the grenade.
@rpc("authority", "call_local", "reliable")
func _rpc_spawn_grenade(index: int, number: int, from: Vector3, dir: Vector3, extra_velocity: Vector3) -> void:
	var w := weapons[index]
	var g := Grenade.create(w.grenade_kind, w.model)
	g.model_scale = w.hold_scale # same size as the one in the hand
	g.damage = w.damage
	g.name = "Globe_%s_%d" % [_thrower.name, number] # same on every peer, see _rpc_shatter_globe
	get_tree().current_scene.add_child(g)
	g.throw(from, dir, w.throw_speed, _thrower)
	g.linear_velocity += extra_velocity


func _switch_to_available() -> void:
	for i in range(1, slots.size()):
		var slot := wrapi(slot_of(_index) + i, 0, slots.size())
		if _next_in_slot(slot) >= 0:
			_equip_slot(slot)
			return
	_show_held() # nothing left to hold: empty hands


# ---------------------------------------------------------------- shooting

## Fires one shot, unless the last one was too recent. An empty magazine starts a
## reload. The candy cane's very last shard starts the bite.
func _shoot(w: WeaponData) -> void:
	var now := Time.get_ticks_msec()
	if now < _next_shot:
		return
	_next_shot = now + w.fire_interval * 1000.0

	# where the end of the barrel is, so the shot can be seen coming out of it
	var rest := Transform3D(Basis.from_euler(_hold_rotation(w) * (PI / 180.0)), w.hold_position)
	var muzzle := global_transform * (rest * (w.muzzle * w.hold_scale))
	if w.shot_kind == LauncherShot.Kind.NONE:
		_rpc_spawn_shard.rpc(_index, _camera.global_position, muzzle, -_camera.global_basis.z)
	else:
		_shot_count += 1
		_rpc_spawn_shot.rpc(_index, _shot_count, _camera.global_position, muzzle, -_camera.global_basis.z)
	w.ammo -= 1
	ammo_changed.emit(w)
	if w.ammo <= 0 and w.reserve > 0:
		_reload()
	elif w.ammo <= 0 and w.sharp_model:
		_trigger = false
		_state = State.BITING # no switching away before the bite
		await get_tree().create_timer(0.25).timeout
		_bite(w)
	elif w.ammo <= 0:
		_trigger = false
		await get_tree().create_timer(0.5).timeout
		if current_weapon() == w and _state == State.IDLE and not _has_any(_index):
			_scroll(-1) # back to the cane, unless a new one was bought just now


func _reload() -> void:
	var w := current_weapon()
	if w == null or _state != State.IDLE or _held == null:
		return
	if w.shard_model == null or w.sharpened or w.reserve <= 0 or w.ammo >= w.max_ammo:
		return
	_state = State.RELOADING
	_sync(false)
	# switching weapons frees the held model, which also stops this from finishing
	_reload_anim(_held, w).finished.connect(_finish_reload.bind(w))


func _finish_reload(w: WeaponData) -> void:
	var amount := mini(w.max_ammo - w.ammo, w.reserve) # shards left in the magazine aren't lost
	w.ammo += amount
	w.reserve -= amount
	_state = State.IDLE
	_sync(false)
	ammo_changed.emit(w)


## Twirls the cane around its hook. Used by the holder and by everyone watching.
func _reload_anim(pivot: Node3D, w: WeaponData) -> Tween:
	if w.shot_kind != LauncherShot.Kind.NONE:
		return _launcher_reload_anim(pivot, w)
	var rest_rot := Quaternion.from_euler(_hold_rotation(w) * (PI / 180.0))
	var spin := func(angle: float) -> void:
		pivot.quaternion = Quaternion(Vector3.RIGHT, angle) * rest_rot
	if _pose_tween:
		_pose_tween.kill()
	_pose_tween = pivot.create_tween()
	var t := _pose_tween
	t.tween_property(pivot, "position", w.hold_position + Vector3(0.02, 0.02, -0.08), w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.tween_method(spin, 0.0, TAU * 2.0, w.reload_time * 0.6) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.tween_property(pivot, "position", w.hold_position, w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	return t


## Tips the barrel up while three lumps drop in at the top, each with a jolt.
func _launcher_reload_anim(pivot: Node3D, w: WeaponData) -> Tween:
	var rest_rot := Quaternion.from_euler(_hold_rotation(w) * (PI / 180.0))
	var up_rot := Quaternion(Vector3.RIGHT, deg_to_rad(28.0)) * rest_rot
	var down := w.hold_position + Vector3(-0.03, -0.02, -0.06)
	if _pose_tween:
		_pose_tween.kill()
	_pose_tween = pivot.create_tween()
	var t := _pose_tween
	t.tween_property(pivot, "position", down, w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(pivot, "quaternion", up_rot, w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	for i in 3:
		t.tween_callback(LauncherFx.load_lump.bind(w.shot_kind, pivot, LAUNCHER_TOP * w.hold_scale, w.reload_time * 0.14))
		t.tween_interval(w.reload_time * 0.14)
		t.tween_property(pivot, "position", down + Vector3(0.0, -0.02, 0.0), w.reload_time * 0.02)
		t.tween_property(pivot, "position", down, w.reload_time * 0.04)
	t.tween_property(pivot, "position", w.hold_position, w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(pivot, "quaternion", rest_rot, w.reload_time * 0.2) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	return t


## Runs on every peer. Only the shooter's copy deals damage.
@rpc("authority", "call_local", "reliable")
func _rpc_spawn_shard(index: int, eye: Vector3, muzzle: Vector3, dir: Vector3) -> void:
	var w := weapons[index]
	var shard := CaneShard.new()
	get_tree().current_scene.add_child(shard)
	shard.fire(w.shard_model, eye, muzzle, dir * w.shard_speed, _thrower)
	if _is_local:
		shard.hit.connect(_on_shard_hit.bind(w))
		shard.hit_globe.connect(_on_globe_hit)
	if _held:
		_recoil(_held, w)


## Runs on every peer: a snowball or a lump of coal flies out. Only the shooter's copy
## decides what it hits, and then everyone gets _rpc_shot_landed.
@rpc("authority", "call_local", "reliable")
func _rpc_spawn_shot(index: int, number: int, eye: Vector3, muzzle: Vector3, dir: Vector3) -> void:
	var w := weapons[index]
	var scene := get_tree().current_scene
	var shot := LauncherShot.new()
	shot.name = "Shot_%s_%d" % [_thrower.name, number] # same on every peer
	scene.add_child(shot)
	shot.fire(w, eye, muzzle, dir, _thrower, _is_local)
	if _is_local:
		shot.landed.connect(_on_shot_landed.bind(index, number))
	LauncherFx.muzzle(w.shot_kind, scene, muzzle, dir)
	if _held:
		_recoil(_held, w)


@rpc("authority", "call_local", "reliable")
func _rpc_shot_landed(index: int, number: int, at: Vector3, normal: Vector3, sticks: bool) -> void:
	var scene := get_tree().current_scene
	var shot := scene.get_node_or_null("Shot_%s_%d" % [_thrower.name, number]) as LauncherShot
	if shot:
		shot.finish()
	var w := weapons[index]
	if w.shot_kind == LauncherShot.Kind.COAL:
		LauncherFx.coal_blast(scene, at, normal, w.blast_radius, sticks)
	else:
		LauncherFx.snow_splat(scene, at, normal, sticks)


func _on_shot_landed(at: Vector3, normal: Vector3, body: Node, shape: int, globe: Grenade, index: int, number: int) -> void:
	var w := weapons[index]
	var on_map := body is StaticBody3D and not body.has_method("take_damage")
	_rpc_shot_landed.rpc(index, number, at, normal, on_map)
	if globe:
		_on_globe_hit(globe)
	if body and _can_hurt(body):
		var headshot := is_head(body, shape)
		var amount := w.shard_head_damage if headshot else w.shard_damage
		if w.slow < 1.0:
			_rpc_slowing_hit.rpc(body.get_path(), amount, w.slow, w.slow_time)
		else:
			_rpc_hit.rpc(body.get_path(), amount)
		hit_landed.emit(headshot)
	if w.blast_radius > 0.0:
		_blast(at + normal * 0.1, w, body)


## Shooter only: hurts everyone close to an explosion, unless there's a wall in between.
## `direct` is whoever the coal itself hit, they already got the full damage.
func _blast(at: Vector3, w: WeaponData, direct: Node) -> void:
	var ball := SphereShape3D.new()
	ball.radius = w.blast_radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = ball
	query.transform.origin = at
	query.collision_mask = 2 # players and dummies
	var done: Array[Node] = [direct]
	for touched in get_world_3d().direct_space_state.intersect_shape(query, 64):
		var body := touched.collider as Node3D
		if body in done or not _can_hurt(body):
			continue
		done.append(body)
		var middle := body.global_position + Vector3.UP * 0.3
		if not FxUtil.map_between(get_world_3d().direct_space_state, at, middle).is_empty():
			continue
		var distance := maxf(at.distance_to(middle) - 0.3, 0.0) # a duck is about this thick
		var amount := w.blast_damage * lerpf(1.0, 0.25, minf(distance / w.blast_radius, 1.0))
		_rpc_hit.rpc(body.get_path(), roundf(amount))
		if body != _thrower:
			hit_landed.emit(false)


## Can we hurt this? Not the map, and not our own team.
func _can_hurt(body: Node) -> bool:
	return body.has_method("take_damage") and not Player.is_safe(body, _thrower)


func _on_shard_hit(body: Node, shape: int, w: WeaponData) -> void:
	if _can_hurt(body):
		var headshot := is_head(body, shape)
		_rpc_hit.rpc(body.get_path(), w.shard_head_damage if headshot else w.shard_damage)
		hit_landed.emit(headshot)


func _on_globe_hit(globe: Grenade) -> void:
	_rpc_shatter_globe.rpc(String(globe.name), globe.global_position, randi())
	hit_landed.emit(false)


## Runs on every peer, so everyone sees the same icicles. Works on anybody's molotov.
@rpc("authority", "call_local", "reliable")
func _rpc_shatter_globe(globe_name: String, at: Vector3, random_seed: int) -> void:
	var globe := get_tree().current_scene.get_node_or_null(globe_name) as Grenade
	if globe:
		globe.shatter()
	var storm := IcicleStorm.new()
	storm.damage = ICICLE_DAMAGE
	storm.head_damage = ICICLE_HEAD_DAMAGE
	storm.attacker = _thrower
	get_tree().current_scene.add_child(storm)
	storm.global_position = at
	storm.start(random_seed)
	if _is_local:
		storm.hit.connect(hit_landed.emit)


static func is_head(body: Node, shape: int) -> bool:
	if body is CollisionObject3D:
		var collision := body as CollisionObject3D
		var shape_node := collision.shape_owner_get_owner(collision.shape_find_owner(shape)) as Node
		return shape_node != null and shape_node.name.begins_with("Head")
	return false


func _stab_damage(w: WeaponData, hit: Dictionary) -> float:
	return w.head_damage if is_head(hit.collider, hit.shape) else w.damage


func _recoil(pivot: Node3D, w: WeaponData) -> void:
	if _pose_tween:
		_pose_tween.kill()
	var rest_rot := Quaternion.from_euler(_hold_rotation(w) * (PI / 180.0))
	pivot.position = w.hold_position + Vector3(0.0, 0.01, 0.05) * w.kick
	pivot.quaternion = Quaternion(Vector3.RIGHT, deg_to_rad(5.0) * w.kick) * rest_rot
	_pose_tween = pivot.create_tween().set_parallel(true)
	_pose_tween.tween_property(pivot, "position", w.hold_position, w.fire_interval * 0.8)
	_pose_tween.tween_property(pivot, "quaternion", rest_rot, w.fire_interval * 0.8)


# ---------------------------------------------------------------- candy cane

func _bite(w: WeaponData) -> void:
	_state = State.BITING
	_sync(false)
	await _bite_anim(_held, w).finished
	_state = State.IDLE
	_sync(false)


## Cane to the beak, CHOMP (this is where it turns sharp), yank it away, munch,
## then point it forward. Used by the holder and by everyone watching.
func _bite_anim(pivot: Node3D, w: WeaponData) -> Tween:
	# the tip goes in the beak, the hand stays out to the right
	var to_mouth := Vector3(-0.78, 0.12, 0.5).normalized()
	var length := CANE_LENGTH * w.hold_scale
	var at_mouth := MOUTH - to_mouth * length
	var bite_rot := Quaternion.from_euler(_aim(to_mouth) * (PI / 180.0))
	var sharp_rot := Quaternion.from_euler(w.sharp_rotation_degrees * (PI / 180.0))

	_nod_head()
	if _pose_tween:
		_pose_tween.kill()
	_pose_tween = pivot.create_tween()
	var t := _pose_tween
	# bring it up, hesitate just outside the beak...
	t.tween_property(pivot, "position", at_mouth - to_mouth * 0.05, 0.35) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	t.parallel().tween_property(pivot, "quaternion", bite_rot, 0.35) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	# ...in it goes
	t.tween_property(pivot, "position", at_mouth + to_mouth * 0.06, 0.1) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_callback(func() -> void:
		w.sharpened = true
		_add_model(pivot, w)
		_crumbs(24)
		if _is_local:
			weapon_changed.emit(w))
	# snap: yanked away, showing off the new point while the duck chews
	t.tween_property(pivot, "position", at_mouth + Vector3(0.0, 0.03, -0.12), 0.14) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_interval(0.12)
	t.tween_callback(_crumbs.bind(8))
	t.tween_interval(0.16)
	t.tween_callback(_crumbs.bind(8))
	t.tween_interval(0.1)
	t.tween_property(pivot, "position", w.hold_position, 0.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	t.parallel().tween_property(pivot, "quaternion", sharp_rot, 0.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	return t


## The duck's head dips onto the cane and chews. The holder feels it in the camera,
## everyone else sees the neck move.
func _nod_head() -> void:
	if not is_instance_valid(_nod) and _thrower: # it goes away with the duck when you switch teams
		for skeleton in _thrower.find_children("*", "Skeleton3D", true, false):
			_nod = HeadNod.new()
			skeleton.add_child(_nod)
			break
	var t := create_tween()
	var last := 0.0
	# [head angle in degrees, seconds to get there]
	for step in [[-8.0, 0.3], [20.0, 0.15], [4.0, 0.14], [10.0, 0.08], [3.0, 0.08], [10.0, 0.08], [3.0, 0.08], [0.0, 0.2]]:
		t.tween_method(_set_nod, deg_to_rad(last), deg_to_rad(step[0]), step[1]).set_trans(Tween.TRANS_SINE)
		last = step[0]


func _set_nod(angle: float) -> void:
	if is_instance_valid(_nod):
		_nod.angle = angle
	if _is_local and _camera:
		_camera.rotation.x = -angle * 0.2 # gentle, so it doesn't make anyone seasick


## Red and white bits falling out of the beak.
func _crumbs(amount: int) -> void:
	var p := FxUtil.candy_crumbs(amount)
	p.direction = Vector3(0.0, 0.8, -1.0)
	p.position = MOUTH + Vector3(0.0, 0.0, -0.06)
	add_child(p)
	p.emitting = true


func _stab(w: WeaponData) -> void:
	_state = State.STABBING
	_sync(false)
	var t := _stab_anim(_held, w)
	t.tween_interval(w.cooldown)
	get_tree().create_timer(0.14).timeout.connect(_stab_hit.bind(w)) # when the point is furthest out
	await t.finished
	_state = State.IDLE
	_sync(false)


## Pull back, thrust at the crosshair, back to the hand.
func _stab_anim(pivot: Node3D, w: WeaponData) -> Tween:
	var rest_rot := Quaternion.from_euler(_hold_rotation(w) * (PI / 180.0))
	var out_rot := Quaternion.from_euler(_aim(Vector3(-0.2, 0.2, -1.0), Vector3.LEFT) * (PI / 180.0))
	if _pose_tween:
		_pose_tween.kill()
	_pose_tween = pivot.create_tween()
	var t := _pose_tween
	t.tween_property(pivot, "position", w.hold_position + Vector3(0.02, 0.02, 0.1), 0.08) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(pivot, "quaternion", out_rot, 0.08)
	t.tween_property(pivot, "position", w.hold_position + Vector3(-0.1, 0.05, -0.25), 0.06) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_property(pivot, "position", w.hold_position, 0.2) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	t.parallel().tween_property(pivot, "quaternion", rest_rot, 0.2)
	return t


func _stab_hit(w: WeaponData) -> void:
	var hit := _stab_target(w.reach)
	if not hit.is_empty() and _can_hurt(hit.collider):
		_rpc_hit.rpc(hit.collider.get_path(), _stab_damage(w, hit))
		hit_landed.emit(is_head(hit.collider, hit.shape))


## Right click with the sharp cane: slower than a stab, but deadly from behind.
func _backstab() -> void:
	var w := current_weapon()
	if w == null or _state != State.IDLE or _held == null or not w.is_melee:
		return
	if w.sharp_model and not w.sharpened:
		return
	_state = State.BACKSTABBING
	_sync(false)
	var t := _backstab_anim(_held, w)
	t.tween_interval(w.cooldown)
	await t.finished
	_state = State.IDLE
	_sync(false)


## Flip into a reverse grip, raise it high, plunge down, twist, back to the hand.
## Used by the holder and by everyone watching.
func _backstab_anim(pivot: Node3D, w: WeaponData) -> Tween:
	var rest_rot := Quaternion.from_euler(_hold_rotation(w) * (PI / 180.0))
	var raised_rot := Quaternion.from_euler(_aim(Vector3(-0.35, -0.35, -1.0), Vector3.RIGHT) * (PI / 180.0))
	var down_rot := Quaternion.from_euler(_aim(Vector3(-0.2, -0.6, -1.0), Vector3.RIGHT) * (PI / 180.0))
	if _pose_tween:
		_pose_tween.kill()
	_pose_tween = pivot.create_tween()
	var t := _pose_tween
	t.tween_property(pivot, "position", Vector3(0.24, 0.16, -0.4), 0.24) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.parallel().tween_property(pivot, "quaternion", raised_rot, 0.24) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	t.parallel().tween_method(_tilt_camera, 0.0, 2.0, 0.24)
	t.tween_interval(0.06)
	t.tween_property(pivot, "position", Vector3(0.1, 0.02, -0.62), 0.08) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.parallel().tween_property(pivot, "quaternion", down_rot, 0.08)
	t.parallel().tween_method(_tilt_camera, 2.0, -3.0, 0.08)
	if _is_local:
		t.tween_callback(_backstab_hit.bind(w))
	# twist it
	t.tween_method(func(angle: float) -> void:
		pivot.quaternion = down_rot * Quaternion(Vector3.BACK, angle), 0.0, deg_to_rad(70.0), 0.16) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	t.tween_property(pivot, "position", w.hold_position, 0.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	t.parallel().tween_property(pivot, "quaternion", rest_rot, 0.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	t.parallel().tween_method(_tilt_camera, -3.0, 0.0, 0.3)
	return t


## Degrees, positive = up. Only the holder's view moves.
func _tilt_camera(degrees: float) -> void:
	if _is_local and _camera:
		_camera.rotation.x = deg_to_rad(degrees)


func _backstab_hit(w: WeaponData) -> void:
	var hit := _stab_target(w.reach)
	if hit.is_empty() or not _can_hurt(hit.collider):
		return
	if _is_behind(hit.collider):
		_rpc_backstab_hit.rpc(hit.collider.get_path(), w.backstab_damage)
	else:
		_rpc_hit.rpc(hit.collider.get_path(), _stab_damage(w, hit))
	hit_landed.emit(is_head(hit.collider, hit.shape))


## Are we behind the target, judging by which way it's facing? Looking up or down
## makes no difference.
func _is_behind(target: Node3D) -> bool:
	var facing := -target.global_basis.z
	var towards: Vector3 = target.global_position - (_thrower as Node3D).global_position
	facing.y = 0.0
	towards.y = 0.0
	return facing.normalized().dot(towards.normalized()) > cos(deg_to_rad(BACKSTAB_ANGLE))


## Holder only: what a stab hits, as {collider, shape}, or {} for nothing that can
## be hurt. Exactly what's under the crosshair counts first. If that misses, a small
## ball is swept forward, so your aim can be a bit off. Walls stop both.
func _stab_target(reach: float) -> Dictionary:
	if not _enabled or not is_inside_tree():
		return {} # died mid-stab
	var eye := _camera.global_position
	var motion := -_camera.global_basis.z * reach
	var exclude: Array[RID] = []
	if _thrower is CollisionObject3D:
		exclude.append((_thrower as CollisionObject3D).get_rid())
	var space := get_world_3d().direct_space_state

	var ray := PhysicsRayQueryParameters3D.create(eye, eye + motion, 1 | 2) # world + players
	ray.exclude = exclude
	ray.hit_from_inside = true # eye pressed right into someone
	var aimed := space.intersect_ray(ray)
	if not aimed.is_empty() and aimed.collider.has_method("take_damage"):
		return aimed

	var ball := SphereShape3D.new()
	ball.radius = 0.15
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = ball
	query.transform.origin = eye
	query.motion = motion
	query.collision_mask = 1 | 2
	query.exclude = exclude
	var touched := _touching(query)
	if not touched.is_empty():
		return touched # already right up against them: the sweep below ignores those
	var travel := space.cast_motion(query) # [safe, unsafe] fractions
	if travel.is_empty() or travel[1] >= 1.0:
		return {}
	query.transform.origin += query.motion * travel[1]
	query.margin = 0.02
	return _touching(query)


## A near miss only counts as a head hit if the body isn't touched as well.
func _touching(query: PhysicsShapeQueryParameters3D) -> Dictionary:
	var found := {}
	for hit in get_world_3d().direct_space_state.intersect_shape(query):
		if hit.collider.has_method("take_damage"):
			if not is_head(hit.collider, hit.shape):
				return hit
			found = hit
	return found


## Like _rpc_hit, plus a burst of crumbs.
@rpc("authority", "call_local", "reliable")
func _rpc_backstab_hit(target: NodePath, damage: float) -> void:
	var body := get_node_or_null(target) as Node3D
	if body == null:
		return
	var crumbs := FxUtil.candy_crumbs(30)
	crumbs.direction = Vector3.UP
	get_tree().current_scene.add_child(crumbs)
	crumbs.global_position = body.global_position + Vector3.UP * 0.35
	crumbs.emitting = true
	body.take_damage(damage, _thrower) # only the target's owner applies it


@rpc("authority", "call_local", "reliable")
func _rpc_hit(target: NodePath, damage: float) -> void:
	var body := get_node_or_null(target)
	if body and body.has_method("take_damage"):
		body.take_damage(damage, _thrower) # only the target's owner applies it


## Like _rpc_hit, but it also slows them down for a moment.
@rpc("authority", "call_local", "reliable")
func _rpc_slowing_hit(target: NodePath, damage: float, slow: float, seconds: float) -> void:
	var body := get_node_or_null(target)
	if body and body.has_method("apply_ice"):
		body.apply_ice(damage, slow, seconds, _thrower)
	elif body and body.has_method("take_damage"):
		body.take_damage(damage, _thrower)


# ---------------------------------------------------------------- telling other players

## Owner -> everyone else: what I'm holding and what I'm doing with it.
func _sync(rebuild: bool) -> void:
	if not _is_local or not is_inside_tree() or multiplayer.get_peers().is_empty():
		return
	_rpc_sync.rpc(_index, int(_state), _held != null, rebuild, _is_sharp())


func _is_sharp() -> bool:
	return _index >= 0 and weapons[_index].sharpened


@rpc("authority", "call_remote", "reliable")
func _rpc_sync(index: int, state: int, holding: bool, rebuild: bool, sharp: bool) -> void:
	if _is_local:
		return
	var prev := _state
	_index = index
	_state = state as State

	if rebuild or holding != (_held != null):
		_clear_held()
		if holding and index >= 0 and index < weapons.size():
			weapons[index].sharpened = sharp
			_build_held(weapons[index])

	if _state == State.SHAKING and prev != State.SHAKING:
		_shake_t = 0.0
		_charged = false
	elif _state == State.THROWING and prev != State.THROWING and _held:
		var pivot := _held
		_throw_anim(pivot).finished.connect(func() -> void:
			if is_instance_valid(pivot):
				pivot.visible = false)
	elif _state == State.BITING and prev != State.BITING and _held:
		_bite_anim(_held, weapons[_index])
	elif _state == State.STABBING and prev != State.STABBING and _held:
		_stab_anim(_held, weapons[_index])
	elif _state == State.BACKSTABBING and prev != State.BACKSTABBING and _held:
		_backstab_anim(_held, weapons[_index])
	elif _state == State.RELOADING and prev != State.RELOADING and _held:
		_reload_anim(_held, weapons[_index])
	elif _state == State.IDLE:
		_charged = false


## Someone joined after we picked something up: tell them what we're holding.
func _on_peer_connected(id: int) -> void:
	await get_tree().create_timer(1.0).timeout # give them time to spawn our player
	if is_inside_tree() and id in multiplayer.get_peers():
		_rpc_sync.rpc_id(id, _index, int(_state), _held != null, true, _is_sharp())
