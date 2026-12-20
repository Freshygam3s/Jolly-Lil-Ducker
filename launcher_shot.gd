class_name LauncherShot
extends Node3D
## A snowball or a burning lump of coal on its way, fired by WeaponManager. It flies in
## an arc. It exists on every peer, but only the shooter's copy decides what it hits:
## the others stop at the map and wait to hear where it landed (see _rpc_shot_landed in
## weapon_manager.gd), so everybody sees the explosion in the same place.

enum Kind { NONE, SNOWBALL, COAL }

## Only on the shooter's machine. `body` is null if it hit `globe`, a flying ice molotov.
signal landed(at: Vector3, normal: Vector3, body: Node, shape: int, globe: Grenade)

const MAX_LIFETIME := 5.0
## Seconds it takes the model to get from the end of the barrel to the crosshair's line.
const JOIN_TIME := 0.15

var _kind := Kind.SNOWBALL
var _velocity := Vector3.ZERO
var _gravity := 0.0
var _radius := 0.07
var _decides := false
var _waiting := false
var _age := 0.0
var _eye := Vector3.ZERO
var _last := Vector3.ZERO # where it was one physics step ago
var _from_muzzle := Vector3.ZERO
var _exclude: Array[RID] = []
var _visual: Node3D
var _model: Node3D
var _tail: Node3D
var _trail: CPUParticles3D


## Add to the tree first. It flies from the shooter's camera, so it starts out exactly
## along the crosshair. Only the model comes out of the barrel.
func fire(weapon: WeaponData, eye: Vector3, muzzle: Vector3, direction: Vector3, shooter: Node, decides: bool) -> void:
	_kind = weapon.shot_kind
	_velocity = direction * weapon.shard_speed
	_gravity = weapon.shot_gravity
	_radius = weapon.shot_radius
	_decides = decides
	_eye = eye
	if shooter is CollisionObject3D:
		_exclude.append((shooter as CollisionObject3D).get_rid())
	global_position = eye
	_last = eye
	_from_muzzle = muzzle - eye

	_visual = Node3D.new()
	_visual.position = _from_muzzle # right away, or the trail starts at the camera
	add_child(_visual)
	_model = weapon.shard_model.instantiate() as Node3D
	_model.scale = Vector3.ONE * _radius # the models have a radius of 1
	_model.rotation = Vector3(randf(), randf(), randf()) * TAU
	_visual.add_child(_model)
	_tail = LauncherFx.tail(_kind, _radius)
	_visual.add_child(_tail)
	_trail = LauncherFx.trail(_kind)
	_visual.add_child(_trail)
	_place_visual(0.0)


func _process(delta: float) -> void:
	if not _waiting:
		_place_visual(delta)


## In between two physics steps, so it flies smoothly at any frame rate.
func _place_visual(delta: float) -> void:
	var path := _last.lerp(global_position, Engine.get_physics_interpolation_fraction())
	_visual.global_position = path + _from_muzzle * clampf(1.0 - _age / JOIN_TIME, 0.0, 1.0)
	_model.rotate_object_local(Vector3(0.8, 0.0, 0.6), -14.0 * delta)
	var direction := _velocity.normalized()
	_tail.look_at(_tail.global_position + direction, Vector3.RIGHT if absf(direction.y) > 0.99 else Vector3.UP)
	_tail.scale = Vector3(1.0, 1.0, clampf(path.distance_to(_eye) * 0.8, 0.01, 1.0)) # grows out of the barrel


func _physics_process(delta: float) -> void:
	_age += delta
	if _age > MAX_LIFETIME:
		finish()
		return
	if _waiting:
		return
	_velocity.y -= _gravity * delta
	var from := global_position
	var to := from + _velocity * delta

	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 2 if _decides else 1) # world + players
	query.exclude = _exclude
	query.hit_from_inside = true # eye pressed right into someone
	var aimed := get_world_3d().direct_space_state.intersect_ray(query)
	if not aimed.is_empty():
		to = aimed.position
	_last = from
	global_position = to
	if not _decides:
		if not aimed.is_empty():
			_waiting = true
			_visual.hide()
		return

	var globe := Grenade.passed_by(get_tree(), from, to, _eye)
	if globe:
		landed.emit(globe.global_position, -_velocity.normalized(), null, 0, globe)
		return
	# it's thicker than a line, so a narrow miss still hits
	var touched := _touching(from, to)
	if not touched.is_empty() and (aimed.is_empty() or touched.collider != aimed.collider):
		var middle: Vector3 = touched.collider.global_position + Vector3.UP * 0.3
		landed.emit(Geometry3D.get_closest_point_to_segment(middle, from, to), -_velocity.normalized(), touched.collider, touched.shape, null)
	elif not aimed.is_empty():
		var normal: Vector3 = aimed.normal if aimed.normal != Vector3.ZERO else -_velocity.normalized()
		landed.emit(aimed.position, normal, aimed.collider, aimed.shape, null)


## The first one it touches that can be hurt. Only a head hit if the body isn't touched as well.
func _touching(from: Vector3, to: Vector3) -> Dictionary:
	var along := (to - from).normalized()
	var capsule := CapsuleShape3D.new()
	capsule.radius = _radius
	capsule.height = maxf(from.distance_to(to), _radius * 2.0)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.transform = Transform3D(Basis(Quaternion(Vector3.UP, along)), (from + to) * 0.5)
	query.collision_mask = 2
	query.exclude = _exclude
	var found := {}
	var nearest := INF
	for hit in get_world_3d().direct_space_state.intersect_shape(query):
		if not hit.collider.has_method("take_damage"):
			continue
		var distance: float = (hit.collider.global_position - from).dot(along)
		if found.is_empty() or distance < nearest - 0.001 \
				or hit.collider == found.collider and WeaponManager.is_head(found.collider, found.shape):
			found = hit
			nearest = distance
	return found


## It landed (or flew too far). The trail stays behind until it has faded.
func finish() -> void:
	if is_queued_for_deletion():
		return
	set_physics_process(false)
	_trail.reparent(get_parent())
	_trail.emitting = false
	get_tree().create_timer(_trail.lifetime).timeout.connect(_trail.queue_free)
	queue_free()
