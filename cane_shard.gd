class_name CaneShard
extends Node3D
## A splinter of candy cane fired by WeaponManager. Flies straight, sticks in
## walls for a while and bursts into crumbs on players and dummies. It exists on every peer,
## but only the shooter listens to `hit`, so damage is only dealt once.

## `shape` says which of the body's collision shapes was hit (head or body).
signal hit(body: Node, shape: int)
## Hit a flying ice molotov.
signal hit_globe(globe: Grenade)

# Longest direction through the model and its middle, so it can fly point first
# (white point in front, so the shooter sees the red end against the snow).
const MODEL_AXIS := Vector3(3.25, -0.886, -3.991)
const MODEL_CENTER := Vector3(0.027, -0.075, 0.08)
const MODEL_LENGTH := 5.22

## Size of the flying shard, in metres.
var length := 0.24
var max_lifetime := 2.0
## Seconds it stays stuck in a wall.
var stick_time := 4.0

var _visual: Node3D
var _velocity := Vector3.ZERO
var _eye := Vector3.ZERO
var _sweep_from := Vector3.ZERO
var _exclude: Array[RID] = []
var _age := 0.0


## Add to the tree first. The shard itself flies exactly along the crosshair, starting
## at `eye` (the shooter's camera), so it always hits what you aim at. Only the model
## starts at the end of the cane, and slides onto that line during the first metres.
func fire(model: PackedScene, eye: Vector3, muzzle: Vector3, velocity: Vector3, shooter: Node) -> void:
	_velocity = velocity
	_eye = eye
	_sweep_from = eye
	if shooter is CollisionObject3D:
		_exclude.append((shooter as CollisionObject3D).get_rid())

	var dir := velocity.normalized()
	var start := eye + dir * dir.dot(muzzle - eye)
	look_at_from_position(start, start + dir, Vector3.RIGHT if absf(dir.y) > 0.99 else Vector3.UP)

	_visual = Node3D.new()
	add_child(_visual)
	_visual.global_position = muzzle
	_visual.create_tween().tween_property(_visual, "position", Vector3.ZERO, 0.12)
	var m := model.instantiate() as Node3D
	var s := length / MODEL_LENGTH
	m.basis = Basis(Quaternion(MODEL_AXIS.normalized(), Vector3.FORWARD)).scaled(Vector3.ONE * s)
	m.position = -(m.basis * MODEL_CENTER)
	_visual.add_child(m)


func _physics_process(delta: float) -> void:
	_age += delta
	if _age > max_lifetime:
		queue_free()
		return

	var next := global_position + _velocity * delta
	var query := PhysicsRayQueryParameters3D.create(_sweep_from, next, 1 | 2) # world + players
	query.exclude = _exclude
	query.hit_from_inside = true # eye pressed right into someone
	var result := get_world_3d().direct_space_state.intersect_ray(query)

	var globe := _globe_between(_sweep_from, result.get("position", next))
	if globe:
		set_physics_process(false)
		hit_globe.emit(globe)
		queue_free()
		return

	if result.is_empty():
		global_position = next
		_sweep_from = next
		_visual.rotate_object_local(Vector3.FORWARD, 25.0 * delta) # spin like a bullet
		return

	set_physics_process(false)
	_visual.create_tween().tween_property(_visual, "position", Vector3.ZERO, 0.02)
	global_position = result.position - _velocity.normalized() * length * 0.3 # most of it sticks out
	var crumbs := FxUtil.candy_crumbs(8)
	crumbs.direction = result.normal if result.normal != Vector3.ZERO else -_velocity.normalized()
	get_parent().add_child(crumbs)
	crumbs.global_position = result.position
	crumbs.emitting = true
	hit.emit(result.collider, result.shape)

	if result.collider is StaticBody3D and not result.collider.has_method("take_damage"):
		var t := create_tween()
		t.tween_interval(stick_time)
		t.tween_property(self, "scale", Vector3.ONE * 0.01, 0.3)
		t.tween_callback(queue_free)
	else:
		queue_free()


## Globes are small and fast, so passing close by counts as a hit.
func _globe_between(from: Vector3, to: Vector3) -> Grenade:
	for globe: Grenade in get_tree().get_nodes_in_group("globe"):
		if not globe.is_shootable():
			continue
		var at := globe.global_position
		var reach := globe.shoot_radius + globe.shoot_radius_per_metre * at.distance_to(_eye)
		if Geometry3D.get_closest_point_to_segment(at, from, to).distance_to(at) <= reach:
			return globe
	return null
