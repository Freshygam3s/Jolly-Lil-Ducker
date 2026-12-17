class_name IcicleStorm
extends Node3D
## What you get for shooting an ice molotov out of the air: it bursts, and icicles
## rain down on everything below. Made by WeaponManager on every peer. Everybody uses
## the same random seed, so the icicles fall in the same places for all players.
##
## Usage: add to the tree, set global_position to where the globe burst, call start().

## An icicle hit somebody (headshot = it hit the head).
signal hit(headshot: bool)

@export var damage := 20.0
@export var head_damage := 30.0
@export var count := 100
## Seconds over which they start falling.
@export var duration := 2.0
## Size of the area they fall on.
@export var radius := 3.0
## If the globe was hit low, the icicles still start at least this high above the ground.
@export var min_height := 5.0
@export var start_speed := 8.0
@export var gravity := 20.0
## How close an icicle has to pass to hit somebody.
@export var hit_radius := 0.15
## Seconds they stay stuck in the ground.
@export var stick_time := 1.2

## Who shot the globe, and gets the kills.
var attacker: Node

const MAX_DROP := 300.0

var _rng := RandomNumberGenerator.new()
var _mesh: CylinderMesh
var _height := 0.0 # where they start falling, relative to this node
var _time := 0.0
var _spawned := 0
var _order: Array[int] = [] # which spot the next icicle falls on
var _turn := 0.0
var _falling: Array[Dictionary] = [] # {node, speed, ground}; a node's origin is its tip


func start(random_seed: int) -> void:
	_rng.seed = random_seed
	_turn = _rng.randf() * TAU
	for i in count:
		_order.insert(_rng.randi_range(0, i), i) # shuffled

	_mesh = CylinderMesh.new()
	_mesh.top_radius = 0.06
	_mesh.bottom_radius = 0.0 # sharp end down
	_mesh.height = 0.55
	_mesh.radial_segments = 5
	_mesh.rings = 1
	_mesh.material = IceField.ice_material()

	var ground := _ray(global_position, Vector3.DOWN * MAX_DROP)
	if not ground.is_empty():
		var wanted: float = ground.position.y + min_height - global_position.y
		if wanted > 0.0:
			# don't start above a roof
			var roof := _ray(global_position, Vector3.UP * wanted)
			_height = wanted if roof.is_empty() else maxf(roof.position.y - global_position.y - 0.3, 0.0)

	_burst(Vector3.ZERO, 40, 6.0)
	_build_mist()
	_build_flash()


func _physics_process(delta: float) -> void:
	if _mesh == null:
		return # not started yet
	_time += delta
	while _spawned < count and _time >= duration * _spawned / count:
		_spawn_icicle()

	for i in range(_falling.size() - 1, -1, -1):
		if _fall(_falling[i], delta):
			_falling.remove_at(i)

	if _spawned >= count and _falling.is_empty() and _time > duration + stick_time + 3.0:
		queue_free()


func _spawn_icicle() -> void:
	# spots are spread evenly (like the seeds of a sunflower) instead of randomly, so
	# standing in the rain always hurts and never comes down to luck
	var spot := _order[_spawned]
	_spawned += 1
	var angle := _turn + spot * 2.39996
	var distance := radius * sqrt((spot + 0.5) / count)
	var size := _rng.randf_range(0.7, 1.4)

	var icicle := Node3D.new()
	var model := MeshInstance3D.new()
	model.mesh = _mesh
	model.position.y = _mesh.height * 0.5
	icicle.add_child(model)
	icicle.scale = Vector3.ONE * size
	icicle.position = Vector3(cos(angle) * distance, _height, sin(angle) * distance)
	add_child(icicle)

	var below := _ray(icicle.global_position, Vector3.DOWN * MAX_DROP)
	_falling.append({
		"node": icicle,
		"speed": start_speed,
		"ground": below.position.y if not below.is_empty() else icicle.global_position.y - MAX_DROP,
		"lands": not below.is_empty(),
	})


## Moves one icicle. Returns true once it's done falling.
func _fall(icicle: Dictionary, delta: float) -> bool:
	var node: Node3D = icicle.node
	icicle.speed += gravity * delta
	var to_go: float = icicle.speed * delta
	# small steps, so a fast one can't skip over anybody
	while to_go > 0.0:
		var step := minf(to_go, hit_radius * 1.5)
		to_go -= step
		node.global_position.y -= step
		if _hit_somebody(node.global_position):
			_burst(to_local(node.global_position), 8, 2.5)
			node.queue_free()
			return true
		if node.global_position.y <= icicle.ground:
			if not icicle.lands:
				node.queue_free() # fell off the map
				return true
			node.global_position.y = icicle.ground - 0.1 # stuck in the ground
			var t := node.create_tween()
			t.tween_interval(stick_time)
			t.tween_property(node, "scale", Vector3.ONE * 0.01, 0.3)
			t.tween_callback(node.queue_free)
			return true
	return false


func _hit_somebody(tip: Vector3) -> bool:
	var ball := SphereShape3D.new()
	ball.radius = hit_radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = ball
	query.transform.origin = tip
	query.collision_mask = 2 # players and dummies
	var target: Node = null
	var headshot := false
	for touched in get_world_3d().direct_space_state.intersect_shape(query):
		if touched.collider.has_method("take_damage") and (target == null or target == touched.collider):
			target = touched.collider
			headshot = headshot or WeaponManager.is_head(target, touched.shape)
	if target == null:
		return false
	# this runs on every peer, only the target's owner applies it
	var by: Node = attacker if is_instance_valid(attacker) else null # may have left the game
	target.take_damage(head_damage if headshot else damage, by)
	if not Player.is_safe(target, by):
		hit.emit(headshot)
	return true


## First piece of the map in that direction; players and dummies don't count.
func _ray(from: Vector3, motion: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, from + motion, 1)
	var exclude: Array[RID] = []
	while true:
		query.exclude = exclude
		var result := get_world_3d().direct_space_state.intersect_ray(query)
		if result.is_empty() or result.collider is StaticBody3D and not result.collider.has_method("take_damage"):
			return result
		exclude.append(result.rid)
	return {}


# ---------------------------------------------------------------- looks

## Splinters of ice flying in all directions.
func _burst(at: Vector3, amount: int, speed: float) -> void:
	var splinter := BoxMesh.new()
	splinter.size = Vector3(0.04, 0.13, 0.04)
	splinter.material = _mesh.material
	var p := CPUParticles3D.new()
	p.mesh = splinter
	p.amount = amount
	p.lifetime = 0.9
	p.one_shot = true
	p.explosiveness = 1.0
	p.spread = 180.0
	p.initial_velocity_min = speed * 0.4
	p.initial_velocity_max = speed
	p.gravity = Vector3(0.0, -9.0, 0.0)
	p.angular_velocity_min = -500.0
	p.angular_velocity_max = 500.0
	p.position = at
	p.finished.connect(p.queue_free)
	add_child(p)
	p.emitting = true


## The frosty cloud the icicles fall out of.
func _build_mist() -> void:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_height = 0.6
	m.emission_ring_radius = radius
	m.emission_ring_inner_radius = 0.0
	m.gravity = Vector3.ZERO
	m.initial_velocity_min = 0.1
	m.initial_velocity_max = 0.4
	m.spread = 180.0
	m.scale_min = 1.0
	m.scale_max = 2.0
	m.color_ramp = FxUtil.alpha_ramp(
		Color(0.85, 0.95, 1.0),
		PackedFloat32Array([0.0, 0.25, 1.0]),
		PackedFloat32Array([0.0, 0.6, 0.0]))

	var mist := GPUParticles3D.new()
	mist.amount = 50
	mist.lifetime = 1.4
	mist.explosiveness = 0.3
	mist.process_material = m
	mist.draw_pass_1 = FxUtil.soft_quad(1.6, Color.WHITE, 0.05)
	mist.position.y = _height + 0.4
	add_child(mist)
	get_tree().create_timer(duration).timeout.connect(mist.set_emitting.bind(false))


func _build_flash() -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(0.5, 0.85, 1.0)
	light.omni_range = 8.0
	light.light_energy = 5.0
	add_child(light)
	var t := light.create_tween()
	t.tween_property(light, "light_energy", 0.0, 0.5)
	t.tween_callback(light.queue_free)
