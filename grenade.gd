class_name Grenade
extends RigidBody3D
## Throwable snow globe grenade.
##
##   ICE_MOLOTOV  shatters on first impact -> IceField on the ground
##                (shot out of the air -> IcicleStorm)
##   SNOW_CLOUD   pops once it has landed and settled -> SnowCloud
##
## Usage:
##   var g := Grenade.create(Grenade.Kind.ICE_MOLOTOV, preload("res://models/Snowglobe_Snowman.glb"))
##   get_tree().current_scene.add_child(g)          # add to the tree FIRST
##   g.throw(cam.global_position, -cam.global_basis.z, 14.0, self)

enum Kind { ICE_MOLOTOV, SNOW_CLOUD }

## Centre of the glass sphere inside the .glb (the "Sphere" node), so the model
## spins around its middle instead of its base.
const GLOBE_CENTER := Vector3(0.0, 0.745, -0.994)

@export var kind: Kind = Kind.ICE_MOLOTOV
@export var model: PackedScene
## The globe is ~2 units wide in the model; 0.12 makes a ~24 cm grenade.
@export var model_scale := 0.12
## Damage per second of the ice it leaves behind (the snow cloud does none).
@export var damage := 12.0

@export_group("Shooting it")
## How close a shard has to pass, in metres. Flying ice molotovs only.
@export var shoot_radius := 0.35
## Added for every metre between the shooter and the globe, to make up for how small
## it looks from far away.
@export var shoot_radius_per_metre := 0.03

@export_group("Snow cloud fuse")
## Never pops sooner than this after first touching something.
@export var min_after_landing := 0.8
## It pops once it has moved slower than this (m/s) ...
@export var settle_speed := 0.5
## ... for this many seconds in a row.
@export var settle_time := 0.3
## Or this long after landing, even if it is still rolling.
@export var max_after_landing := 4.0

@export_group("Rolling")
## Spin damping while flying (0 = free spin).
@export var air_angular_damp := 0.5
## After the first touch these stop it from rolling on and on.
@export var landed_linear_damp := 1.5
@export var landed_angular_damp := 6.0
## Failsafe: always detonates after this many seconds in the world.
@export var max_lifetime := 20.0

var _thrower: Node
var _landed := false
var _detonated := false
var _pending := false
var _age := 0.0
var _since_landing := 0.0
var _still_time := 0.0


static func create(grenade_kind: Kind, globe_model: PackedScene) -> Grenade:
	var g := Grenade.new()
	g.kind = grenade_kind
	g.model = globe_model
	return g


func _ready() -> void:
	add_to_group("globe")
	mass = 0.5
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 4
	angular_damp = air_angular_damp
	var pm := PhysicsMaterial.new()
	pm.bounce = 0.15 # small hops instead of big bounces
	pm.friction = 1.0
	physics_material_override = pm

	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = model_scale # globe radius is 1 in model units
	col.shape = shape
	add_child(col)

	if model:
		var m := model.instantiate() as Node3D
		m.scale = Vector3.ONE * model_scale
		m.position = -GLOBE_CENTER * model_scale
		add_child(m)

	body_entered.connect(_on_hit)


## Call after add_child(). `thrower` (optional) is ignored by collisions so you
## don't hit yourself.
func throw(from: Vector3, direction: Vector3, speed := 14.0, thrower: Node = null) -> void:
	_thrower = thrower
	if thrower is PhysicsBody3D:
		add_collision_exception_with(thrower)
	global_position = from
	linear_velocity = direction.normalized() * speed
	angular_velocity = Vector3(randf_range(-6.0, 6.0), randf_range(-6.0, 6.0), randf_range(-6.0, 6.0))


func _on_hit(_body: Node) -> void:
	if _landed:
		return
	_landed = true
	# stop it rolling on forever
	linear_damp = landed_linear_damp
	angular_damp = landed_angular_damp
	if kind == Kind.ICE_MOLOTOV:
		_pending = true # molotov-style: breaks on contact


## Everything that spawns happens in _physics_process, not inside the collision
## callback (adding physics objects while the engine is mid-collision gives errors).
func _physics_process(delta: float) -> void:
	if _detonated:
		return
	_age += delta
	if global_position.y < -100.0:
		queue_free() # fell out of the world
		return
	if _age >= max_lifetime:
		_pending = true

	if _landed:
		_since_landing += delta
		if kind == Kind.SNOW_CLOUD:
			# wait until it has actually stopped, not just until a timer runs out mid-bounce
			_still_time = _still_time + delta if linear_velocity.length() < settle_speed else 0.0
			var settled := _since_landing >= min_after_landing and _still_time >= settle_time
			if settled or _since_landing >= max_after_landing:
				_pending = true

	if _pending:
		_explode()


func detonate() -> void:
	_pending = true


## Can it still be shot out of the air?
func is_shootable() -> bool:
	return kind == Kind.ICE_MOLOTOV and not _landed and not _pending and not _detonated


## The flying ice molotov that gets shot down by something going from `from` to `to`, or
## null. They are small and fast, so passing close by counts. `eye` is where it was shot from.
static func passed_by(tree: SceneTree, from: Vector3, to: Vector3, eye: Vector3) -> Grenade:
	for globe: Grenade in tree.get_nodes_in_group("globe"):
		if not globe.is_shootable():
			continue
		var at := globe.global_position
		var reach := globe.shoot_radius + globe.shoot_radius_per_metre * at.distance_to(eye)
		if Geometry3D.get_closest_point_to_segment(at, from, to).distance_to(at) <= reach:
			return globe
	return null


## Gone without leaving ice on the ground (the icicle storm takes over).
func shatter() -> void:
	_detonated = true
	queue_free()


func _explode() -> void:
	_detonated = true

	# drop the effect onto the floor under the grenade (also works if it hit a wall or a duck)
	var from := global_position + Vector3.UP * 0.2
	var hit := FxUtil.map_between(get_world_3d().direct_space_state, from, from + Vector3.DOWN * 4.0)
	var pos: Vector3 = hit.get("position", global_position)

	var fx: Node3D
	if kind == Kind.ICE_MOLOTOV:
		fx = IceField.new()
		fx.damage_per_second = damage
		if is_instance_valid(_thrower):
			fx.attacker = _thrower
	else:
		fx = SnowCloud.new()
	get_tree().current_scene.add_child(fx)
	fx.global_position = pos

	queue_free()
