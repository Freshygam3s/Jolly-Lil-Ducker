class_name IceField
extends Node3D
## "Ice molotov": a frozen patch on the ground with sharp ice spikes erupting
## outward, flying shards, cold mist and a damage/slow zone. Needs Godot 4.1+.
##
## Gameplay hook: every `tick` seconds, bodies standing inside get
##   body.apply_ice(damage, slow, seconds, attacker)   if they have that method, else
##   body.take_damage(damage, attacker)                if they have that one.

@export var radius := 3.0
@export var duration := 7.0
@export var damage_per_second := 12.0
## 0.5 = target moves at half speed (your player script decides what to do with it)
@export var slow := 0.5
@export var tick := 0.5

## Who threw it, and gets the kills.
var attacker: Node

var _disc_mat: StandardMaterial3D
var _spikes: Array[Node3D] = []
var _mist: GPUParticles3D
var _light: OmniLight3D
var _area: Area3D
var _timer: Timer


func _ready() -> void:
	add_to_group("ice_field")
	_build_disc()
	_build_spikes()
	_build_shards()
	_build_mist()
	_build_light()
	_build_damage_area()
	get_tree().create_timer(duration).timeout.connect(_end)


static func ice_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.65, 0.92, 1.0, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.05
	mat.emission_enabled = true
	mat.emission = Color(0.25, 0.65, 1.0)
	mat.emission_energy_multiplier = 0.8
	return mat


func _build_disc() -> void:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.7, 1.0])
	g.colors = PackedColorArray([
		Color(0.6, 0.9, 1.0, 0.85),
		Color(0.6, 0.9, 1.0, 0.6),
		Color(0.6, 0.9, 1.0, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)

	_disc_mat = StandardMaterial3D.new()
	_disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_disc_mat.albedo_texture = tex
	_disc_mat.roughness = 0.1
	_disc_mat.emission_enabled = true
	_disc_mat.emission = Color(0.3, 0.7, 1.0)
	_disc_mat.emission_energy_multiplier = 0.6

	var plane := PlaneMesh.new()
	plane.size = Vector2(radius * 2.0, radius * 2.0)
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = _disc_mat
	mi.position.y = 0.03 # just above the floor to avoid z-fighting
	mi.scale = Vector3(0.1, 1.0, 0.1)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

	# frost spreads out from the impact point
	create_tween().tween_property(mi, "scale", Vector3.ONE, 0.35) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func _build_spikes() -> void:
	var mat := ice_material()
	var count := int(radius * 7.0)
	for i in count:
		var h := randf_range(0.5, 1.5)
		var dist := radius * 0.9 * sqrt(randf())
		var ang := randf() * TAU

		var spike := Node3D.new()
		spike.position = Vector3(cos(ang) * dist, 0.0, sin(ang) * dist)
		spike.rotation = Vector3(randf_range(-0.3, 0.3), randf() * TAU, randf_range(-0.3, 0.3))

		var cone := CylinderMesh.new()
		cone.top_radius = 0.0 # sharp tip
		cone.bottom_radius = randf_range(0.08, 0.2)
		cone.height = h
		cone.radial_segments = 5 # low-poly = faceted, crystal look
		cone.rings = 1

		var mi := MeshInstance3D.new()
		mi.mesh = cone
		mi.material_override = mat
		mi.position.y = h * 0.5 # base sits on the node origin
		spike.add_child(mi)

		spike.scale = Vector3(1.0, 0.001, 1.0)
		add_child(spike)
		_spikes.append(spike)

		# spikes erupt in a ripple, centre first
		var delay := (dist / radius) * 0.5 + randf() * 0.1
		var t := create_tween()
		t.tween_interval(delay)
		t.tween_property(spike, "scale", Vector3.ONE, 0.25) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _build_shards() -> void:
	var m := ParticleProcessMaterial.new()
	m.direction = Vector3.UP
	m.spread = 70.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 8.0
	m.gravity = Vector3(0.0, -14.0, 0.0)
	m.angle_min = 0.0
	m.angle_max = 360.0
	m.angular_velocity_min = -540.0
	m.angular_velocity_max = 540.0
	m.scale_min = 0.5
	m.scale_max = 1.4

	var shard := BoxMesh.new()
	shard.size = Vector3(0.05, 0.16, 0.05)
	shard.material = ice_material()

	var p := GPUParticles3D.new()
	p.amount = 60
	p.lifetime = 1.4
	p.one_shot = true
	p.explosiveness = 1.0
	p.process_material = m
	p.draw_pass_1 = shard
	p.position.y = 0.3
	add_child(p)


func _build_mist() -> void:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_height = 0.1
	m.emission_ring_radius = radius * 0.9
	m.emission_ring_inner_radius = 0.0 # full disc
	m.direction = Vector3.UP
	m.spread = 15.0
	m.initial_velocity_min = 0.2
	m.initial_velocity_max = 0.5
	m.gravity = Vector3.ZERO
	m.scale_min = 0.8
	m.scale_max = 1.6
	m.scale_curve = FxUtil.curve([Vector2(0, 0.5), Vector2(1, 1.2)])
	m.color_ramp = FxUtil.alpha_ramp(
		Color(0.75, 0.92, 1.0),
		PackedFloat32Array([0.0, 0.3, 1.0]),
		PackedFloat32Array([0.0, 0.35, 0.0]))

	_mist = GPUParticles3D.new()
	_mist.amount = 40
	_mist.lifetime = 2.5
	_mist.process_material = m
	_mist.draw_pass_1 = FxUtil.soft_quad(1.0, Color.WHITE, 0.05, true)
	add_child(_mist)


func _build_light() -> void:
	_light = OmniLight3D.new()
	_light.light_color = Color(0.4, 0.8, 1.0)
	_light.omni_range = radius * 1.6
	_light.light_energy = 0.0
	_light.position.y = 0.8
	add_child(_light)
	create_tween().tween_property(_light, "light_energy", 2.0, 0.2)


func _build_damage_area() -> void:
	_area = Area3D.new()
	_area.collision_mask = 1 | 2 # world + players (Player.tscn is on layer 2)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = radius
	cyl.height = 1.6
	cs.shape = cyl
	cs.position.y = 0.8
	_area.add_child(cs)
	add_child(_area)

	_timer = Timer.new()
	_timer.wait_time = tick
	_timer.autostart = true
	_timer.timeout.connect(_on_tick)
	add_child(_timer)


func _on_tick() -> void:
	var by: Node = attacker if is_instance_valid(attacker) else null # may have left the game
	for body in _area.get_overlapping_bodies():
		if body.has_method("apply_ice"):
			body.apply_ice(damage_per_second * tick, slow, tick * 2.0, by)
		elif body.has_method("take_damage"):
			body.take_damage(damage_per_second * tick, by)


func _end() -> void:
	_timer.stop()
	_area.set_deferred("monitoring", false)
	_mist.emitting = false

	var t := create_tween().set_parallel(true)
	for s in _spikes:
		t.tween_property(s, "position:y", -1.6, 0.8).set_delay(randf() * 0.4) # sink into the ground
	t.tween_property(_disc_mat, "albedo_color:a", 0.0, 1.0)
	t.tween_property(_light, "light_energy", 0.0, 1.0)
	t.chain().tween_callback(queue_free)
