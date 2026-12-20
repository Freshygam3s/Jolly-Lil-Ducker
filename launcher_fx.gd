class_name LauncherFx
extends RefCounted
## Everything you see when the snowball and coal launchers are used: at the barrel, on
## the way, and where it lands. WeaponManager and LauncherShot call these on every peer.
## They only look nice: the damage is in weapon_manager.gd.

const SNOWBALL_SCENE := preload("res://Models/Snowball.glb")
const COAL_SCENE := preload("res://Models/Coal.glb")

const SNOW := Color(0.94, 0.97, 1.0)
const SMOKE := Color(0.13, 0.12, 0.12)
const FIRE: Array[Color] = [Color(1.0, 0.93, 0.55), Color(1.0, 0.55, 0.1), Color(0.75, 0.16, 0.03), Color(0.1, 0.06, 0.05)]

# Textures, meshes and materials are made once and shared by all shots.
static var _made := {}


## Make everything before the first shot, so that one doesn't stutter.
static func warm_up() -> void:
	for soft in [true, false]:
		_blob(soft)
	for kind in [LauncherShot.Kind.SNOWBALL, LauncherShot.Kind.COAL]:
		_lump(kind)
		_tail_mesh(kind)


# ---------------------------------------------------------------- at the barrel

static func muzzle(kind: LauncherShot.Kind, parent: Node, at: Vector3, direction: Vector3) -> void:
	if kind == LauncherShot.Kind.SNOWBALL:
		var powder := _burst(_puff(0.16), 10, 0.35)
		_move(powder, 14.0, 0.8, 3.0, Vector3.ZERO)
		_fade(powder, [SNOW], 0.65)
		_scale(powder, 0.6, 1.3, [Vector2(0.0, 0.4), Vector2(1.0, 1.5)])
		_start(powder, parent, at, direction)
		var flakes := _burst(_dot(0.018), 18, 0.6)
		_move(flakes, 25.0, 1.5, 6.0, Vector3(0.0, -3.0, 0.0))
		_fade(flakes, [Color.WHITE], 1.0)
		_start(flakes, parent, at, direction)
		return

	var flame := _burst(_puff(0.2), 9, 0.16)
	_move(flame, 12.0, 1.5, 4.5, Vector3.ZERO)
	_fade(flame, [FIRE[0], FIRE[1], FIRE[2]], 1.0)
	_scale(flame, 0.6, 1.2, [Vector2(0.0, 0.6), Vector2(0.5, 1.2), Vector2(1.0, 0.5)])
	_start(flame, parent, at, direction)
	var smoke := _burst(_puff(0.22), 9, 0.9)
	_move(smoke, 22.0, 0.4, 2.0, Vector3(0.0, 0.7, 0.0))
	_fade(smoke, [SMOKE, SMOKE.lightened(0.25)], 0.45)
	_scale(smoke, 0.6, 1.2, [Vector2(0.0, 0.4), Vector2(1.0, 1.9)])
	_start(smoke, parent, at, direction)
	_start(_sparks(14, 0.35, 3.0, 8.0, 18.0), parent, at, direction)
	_flash(parent, at, 0.6, 3.0, 0.1)


## The coal launcher's chimney never stops smoking. Add it to the held weapon.
static func chimney_smoke() -> CPUParticles3D:
	var p := _burst(_puff(0.05), 8, 1.3)
	p.one_shot = false
	p.explosiveness = 0.0
	_move(p, 10.0, 0.05, 0.12, Vector3(0.0, 0.12, 0.0))
	p.direction = Vector3.UP
	_fade(p, [SMOKE, SMOKE.lightened(0.3)], 0.35)
	_scale(p, 0.6, 1.0, [Vector2(0.0, 0.4), Vector2(1.0, 2.0)])
	p.ready.connect(p.set_emitting.bind(true))
	return p


## A lump dropping into the top of the launcher. `seconds` is how long it falls.
static func load_lump(kind: LauncherShot.Kind, holder: Node3D, to: Vector3, seconds: float) -> void:
	var lump := MeshInstance3D.new()
	lump.mesh = _lump(kind)
	lump.scale = Vector3.ONE * 0.018
	lump.position = to + Vector3(0.0, 0.22, 0.0)
	holder.add_child(lump)
	var t := lump.create_tween()
	t.tween_property(lump, "position", to, seconds).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	t.tween_callback(func() -> void:
		var at := lump.global_position
		var scene := lump.get_tree().current_scene
		if kind == LauncherShot.Kind.SNOWBALL:
			var powder := _burst(_puff(0.07), 6, 0.35)
			_move(powder, 70.0, 0.1, 0.5, Vector3.ZERO)
			_fade(powder, [SNOW], 0.7)
			_start(powder, scene, at, Vector3.UP)
		else:
			_start(_sparks(7, 0.4, 0.5, 1.6, 45.0, 0.35), scene, at, Vector3.UP)
		lump.queue_free())


# ---------------------------------------------------------------- on the way

## A streak right behind it, pointing along +Z.
static func tail(kind: LauncherShot.Kind, radius: float) -> Node3D:
	var pivot := Node3D.new()
	var streak := MeshInstance3D.new()
	streak.mesh = _tail_mesh(kind)
	streak.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	streak.scale = Vector3(radius * 0.8, radius * 0.8, 0.9)
	pivot.add_child(streak)
	if kind == LauncherShot.Kind.COAL:
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.74, 0.4)
		light.light_energy = 0.5
		light.omni_range = 2.0
		pivot.add_child(light)
	return pivot


## Powder or smoke that stays hanging in the air.
static func trail(kind: LauncherShot.Kind) -> CPUParticles3D:
	var p: CPUParticles3D
	if kind == LauncherShot.Kind.SNOWBALL:
		p = _burst(_puff(0.1), 30, 0.4)
		_move(p, 180.0, 0.0, 0.3, Vector3(0.0, -0.6, 0.0))
		_fade(p, [SNOW], 0.5)
		_scale(p, 0.5, 1.0, [Vector2(0.0, 0.6), Vector2(1.0, 1.4)])
	else:
		p = _burst(_puff(0.24), 90, 0.8)
		_move(p, 180.0, 0.0, 0.5, Vector3(0.0, 0.5, 0.0))
		_fade(p, [FIRE[1], SMOKE, SMOKE.lightened(0.2)], 0.5)
		_scale(p, 0.5, 1.0, [Vector2(0.0, 0.5), Vector2(1.0, 1.8)])
	p.finished.disconnect(p.queue_free) # LauncherShot takes care of it
	p.one_shot = false
	p.explosiveness = 0.0
	p.ready.connect(p.set_emitting.bind(true))
	return p


# ---------------------------------------------------------------- where it lands

## `sticks` is false on ducks, so there's no snow left hanging in the air.
static func snow_splat(parent: Node, at: Vector3, normal: Vector3, sticks: bool) -> void:
	var chunks := _burst(_lump(LauncherShot.Kind.SNOWBALL), 16, 0.7)
	_move(chunks, 65.0, 1.0, 3.8, Vector3(0.0, -9.0, 0.0))
	_scale(chunks, 0.01, 0.032, [Vector2(0.0, 1.0), Vector2(0.7, 1.0), Vector2(1.0, 0.0)])
	_start(chunks, parent, at, normal)
	var powder := _burst(_puff(0.3), 12, 0.55)
	_move(powder, 75.0, 0.3, 1.8, Vector3(0.0, -0.5, 0.0))
	_fade(powder, [SNOW], 0.8)
	_scale(powder, 0.6, 1.2, [Vector2(0.0, 0.4), Vector2(0.3, 1.1), Vector2(1.0, 1.5)])
	_start(powder, parent, at, normal)
	var flakes := _burst(_dot(0.02), 24, 1.3)
	_move(flakes, 80.0, 0.4, 2.2, Vector3(0.0, -1.6, 0.0))
	flakes.damping_min = 1.0
	flakes.damping_max = 2.0
	_fade(flakes, [Color.WHITE], 1.0)
	_start(flakes, parent, at, normal)
	if not sticks:
		return

	var decal := _decal(parent, at, normal, 0.65, SNOW, false)
	var lump := MeshInstance3D.new() # what's left of the ball, flattened against the wall
	lump.mesh = _lump(LauncherShot.Kind.SNOWBALL)
	parent.add_child(lump)
	lump.global_transform = Transform3D(_facing(normal) * Basis.from_scale(Vector3(0.1, 0.035, 0.1)), at)
	var t := lump.create_tween()
	t.tween_interval(3.0)
	if normal.y < 0.5: # slides off the wall
		t.tween_property(lump, "global_position", at + Vector3.DOWN * 0.15, 2.0).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		t.parallel()
	t.tween_property(lump, "scale", Vector3.ONE * 0.005, 2.0)
	t.tween_callback(lump.queue_free)
	_fade_decal(decal, 4.0)


static func coal_blast(parent: Node3D, at: Vector3, normal: Vector3, radius: float, sticks: bool) -> void:
	var fire := _burst(_puff(0.9), 20, 0.5)
	fire.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	fire.emission_sphere_radius = 0.25
	_move(fire, 75.0, 0.8, 4.0, Vector3(0.0, 1.0, 0.0))
	fire.damping_min = 3.0
	fire.damping_max = 5.0
	_fade(fire, FIRE, 1.0)
	_scale(fire, 0.6, 1.3, [Vector2(0.0, 0.3), Vector2(0.25, 1.1), Vector2(1.0, 1.3)])
	_start(fire, parent, at, normal)
	var smoke := _burst(_puff(1.0), 18, 2.0)
	smoke.explosiveness = 0.75
	smoke.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	smoke.emission_sphere_radius = 0.4
	_move(smoke, 40.0, 0.5, 1.8, Vector3(0.0, 0.5, 0.0))
	smoke.damping_min = 0.6
	smoke.damping_max = 1.2
	_fade(smoke, [SMOKE, SMOKE.lightened(0.12), SMOKE.lightened(0.3)], 0.6)
	_scale(smoke, 0.6, 1.2, [Vector2(0.0, 0.3), Vector2(0.3, 1.0), Vector2(1.0, 1.7)])
	_start(smoke, parent, at, Vector3.UP)
	_start(_sparks(45, 0.8, 3.0, 10.0, 80.0), parent, at, normal)
	_flash(parent, at + normal * 0.5, 5.0, radius * 3.0, 0.4)
	_ring(parent, at + normal * 0.04, normal, radius)
	_shake(parent, at, 0.06, radius * 4.0)

	if sticks:
		_fade_decal(_decal(parent, at, normal, 2.8, Color(0.02, 0.018, 0.018, 0.95), true), 8.0)
	var space := parent.get_world_3d().direct_space_state
	for i in 9:
		_hot_coal(parent, space, at + normal * 0.1, Vector3(randfn(0.0, 1.0), 0.0, randfn(0.0, 1.0)).normalized() * randf_range(0.4, radius * 0.9))


## A glowing piece that flies off in an arc and keeps lying on the ground for a while.
static func _hot_coal(parent: Node3D, space: PhysicsDirectSpaceState3D, from: Vector3, away: Vector3) -> void:
	var wall := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + away, 1))
	if not wall.is_empty():
		away = (wall.position - from) * 0.8
	var over := from + away + Vector3.UP * 0.3
	var ground := space.intersect_ray(PhysicsRayQueryParameters3D.create(over, over + Vector3.DOWN * 6.0, 1))
	var to: Vector3 = ground.get("position", over + Vector3.DOWN * 6.0)
	var size := randf_range(0.02, 0.05)
	var piece := MeshInstance3D.new()
	piece.mesh = _lump(LauncherShot.Kind.COAL)
	piece.scale = Vector3.ONE * size
	piece.rotation = Vector3(randf(), randf(), randf()) * TAU
	parent.add_child(piece)
	var seconds := randf_range(0.35, 0.65)
	var height := randf_range(0.4, 1.1)
	var t := piece.create_tween()
	t.tween_method(func(x: float) -> void:
		piece.global_position = from.lerp(to + Vector3.UP * size * 0.5, x) + Vector3.UP * height * 4.0 * x * (1.0 - x),
		0.0, 1.0, seconds)
	t.parallel().tween_property(piece, "rotation", piece.rotation + Vector3(8.0, 5.0, 3.0), seconds)
	t.tween_interval(randf_range(1.5, 3.0) if not ground.is_empty() else 0.0)
	t.tween_property(piece, "scale", Vector3.ONE * 0.001, 0.8)
	t.tween_callback(piece.queue_free)


## Shows how far the explosion reaches.
static func _ring(parent: Node, at: Vector3, normal: Vector3, radius: float) -> void:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.6, 0.88, 1.0])
	gradient.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 0), Color.WHITE, Color(1, 1, 1, 0)])
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(0.5, 0.0)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_texture = texture
	material.albedo_color = Color(1.0, 0.6, 0.2, 0.9)
	var ring := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE * 2.0
	plane.material = material
	ring.mesh = plane
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(ring)
	ring.global_transform = Transform3D(_facing(normal) * Basis.from_scale(Vector3.ONE * 0.2), at)
	var t := ring.create_tween().set_parallel(true)
	t.tween_property(ring, "scale", Vector3.ONE * radius, 0.35).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(material, "albedo_color:a", 0.0, 0.35).set_ease(Tween.EASE_IN)
	t.chain().tween_callback(ring.queue_free)


static func _flash(parent: Node, at: Vector3, energy: float, reach: float, seconds: float) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.74, 0.4)
	light.light_energy = energy
	light.omni_range = reach
	parent.add_child(light)
	light.global_position = at
	var t := light.create_tween()
	t.tween_property(light, "light_energy", 0.0, seconds)
	t.tween_callback(light.queue_free)


## Moves the view a little, not where you aim. Less from further away.
static func _shake(parent: Node, at: Vector3, strength: float, reach: float) -> void:
	var camera := parent.get_viewport().get_camera_3d()
	if camera == null:
		return
	strength *= clampf(1.0 - camera.global_position.distance_to(at) / reach, 0.0, 1.0)
	if strength <= 0.0:
		return
	var t := camera.create_tween()
	t.tween_method(func(left: float) -> void:
		camera.h_offset = randf_range(-1.0, 1.0) * strength * left
		camera.v_offset = randf_range(-1.0, 1.0) * strength * left,
		1.0, 0.0, 0.4)


# ---------------------------------------------------------------- building blocks

static func _burst(mesh: Mesh, amount: int, seconds: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.mesh = mesh
	p.amount = amount
	p.lifetime = seconds
	p.lifetime_randomness = 0.3
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	p.angle_min = -180.0
	p.angle_max = 180.0
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emitting = false
	p.finished.connect(p.queue_free)
	return p


static func _move(p: CPUParticles3D, spread: float, slowest: float, fastest: float, gravity: Vector3) -> void:
	p.spread = spread
	p.initial_velocity_min = slowest
	p.initial_velocity_max = fastest
	p.gravity = gravity


## Goes through the colors while it fades away.
static func _fade(p: CPUParticles3D, colors: Array[Color], alpha: float) -> void:
	var offsets := PackedFloat32Array()
	var ramp := PackedColorArray()
	for i in colors.size():
		offsets.append(0.8 * i / colors.size())
		ramp.append(Color(colors[i], alpha))
	offsets.append(1.0)
	ramp.append(Color(colors[-1], 0.0))
	var gradient := Gradient.new()
	gradient.offsets = offsets
	gradient.colors = ramp
	p.color_ramp = gradient


static func _scale(p: CPUParticles3D, smallest: float, biggest: float, over_time: Array) -> void:
	p.scale_amount_min = smallest
	p.scale_amount_max = biggest
	p.scale_amount_curve = FxUtil.curve(over_time).curve


static func _start(p: CPUParticles3D, parent: Node, at: Vector3, direction: Vector3) -> void:
	p.direction = direction
	parent.add_child(p)
	p.global_position = at
	p.emitting = true


static func _sparks(amount: int, seconds: float, slowest: float, fastest: float, spread: float, size := 1.0) -> CPUParticles3D:
	if not _made.has("spark"):
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.vertex_color_use_as_albedo = true
		var spark := BoxMesh.new()
		spark.size = Vector3(0.014, 0.11, 0.014)
		spark.material = material
		_made["spark"] = spark
	var p := _burst(_made["spark"], amount, seconds)
	_move(p, spread, slowest, fastest, Vector3(0.0, -9.0, 0.0))
	p.angle_min = 0.0
	p.angle_max = 0.0
	p.particle_flag_align_y = true # long side along the way it flies
	_scale(p, 0.4 * size, 1.2 * size, [Vector2(0.0, 1.0), Vector2(1.0, 0.0)])
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	gradient.colors = PackedColorArray([FIRE[0], FIRE[1], FIRE[2]])
	p.color_ramp = gradient
	return p


## Snow on a wall, or the black spot an explosion leaves.
static func _decal(parent: Node, at: Vector3, normal: Vector3, size: float, color: Color, soft: bool) -> Decal:
	var decal := Decal.new()
	decal.texture_albedo = _blob(soft)
	decal.modulate = color
	decal.size = Vector3(size, 0.3, size)
	decal.normal_fade = 0.4 # not on the sides of things
	parent.add_child(decal)
	decal.global_transform = Transform3D(_facing(normal).rotated(normal, randf() * TAU), at)
	return decal


static func _fade_decal(decal: Decal, seconds: float) -> void:
	var t := decal.create_tween()
	t.tween_interval(seconds)
	t.tween_property(decal, "modulate:a", 0.0, 2.0)
	t.tween_callback(decal.queue_free)


## A rotation with +Y pointing along `normal`.
static func _facing(normal: Vector3) -> Basis:
	return Basis(Quaternion(Vector3.UP, normal)) if normal.y > -0.999 else Basis(Vector3.RIGHT, PI)


## Cloudy, for smoke, powder and fire.
static func _puff(size: float) -> QuadMesh:
	var key := "puff %.3f" % size
	if not _made.has(key):
		var quad := FxUtil.soft_quad(size, Color.WHITE, 0.05)
		var material := quad.material as StandardMaterial3D
		material.albedo_texture = _blob(true)
		material.billboard_keep_scale = true # also hides the ones that haven't started yet
		_made[key] = quad
	return _made[key]


static func _dot(size: float) -> QuadMesh:
	var key := "dot %.3f" % size
	if not _made.has(key):
		var quad := FxUtil.soft_quad(size, Color.WHITE, 0.5)
		(quad.material as StandardMaterial3D).billboard_keep_scale = true
		_made[key] = quad
	return _made[key]


## The mesh out of the projectile's own model (radius 1).
static func _lump(kind: LauncherShot.Kind) -> Mesh:
	var key := "lump %d" % kind
	if not _made.has(key):
		var model := (SNOWBALL_SCENE if kind == LauncherShot.Kind.SNOWBALL else COAL_SCENE).instantiate()
		_made[key] = (model.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		model.free()
	return _made[key]


## A cone, 1 long and with a radius of 1, that fades out towards the point.
static func _tail_mesh(kind: LauncherShot.Kind) -> Mesh:
	var key := "tail %d" % kind
	if _made.has(key):
		return _made[key]
	var head := Color(SNOW, 0.3) if kind == LauncherShot.Kind.SNOWBALL else Color(FIRE[1], 0.5)
	var end := Color(SNOW, 0.0) if kind == LauncherShot.Kind.SNOWBALL else Color(FIRE[2], 0.0)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring in 4:
		for i in 12:
			for corner: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var angle := TAU * (i + corner.x) / 12.0
				var z := (ring + corner.y) / 4.0
				surface.set_color(head.lerp(end, z))
				surface.add_vertex(Vector3(cos(angle) * (1.0 - z), sin(angle) * (1.0 - z), z))
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	surface.set_material(material)
	_made[key] = surface.commit()
	return _made[key]


## A white blob on nothing: a soft cloud, or a splat with a ragged edge and some drops.
static func _blob(soft: bool) -> Texture2D:
	var key := "blob %s" % soft
	if _made.has(key):
		return _made[key]
	const SIZE := 96
	var noise := FastNoiseLite.new()
	noise.seed = 5
	noise.frequency = 1.1 if soft else 1.6
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	for y in SIZE:
		for x in SIZE:
			var at := (Vector2(x, y) + Vector2.ONE * 0.5) / SIZE * 2.0 - Vector2.ONE
			var distance := at.length()
			var alpha: float
			if soft:
				alpha = smoothstep(1.0, 0.1, distance + noise.get_noise_2dv(at * 1.5) * 0.45)
				alpha *= smoothstep(1.0, 0.75, distance)
			else:
				var edge := 0.58 + noise.get_noise_2dv(at.normalized() * 0.9) * 0.55
				alpha = smoothstep(edge + 0.1, edge - 0.1, distance)
				alpha = maxf(alpha, smoothstep(0.42, 0.5, noise.get_noise_2dv(at * 4.0 + Vector2(9.0, 4.0))))
				alpha *= smoothstep(1.0, 0.85, distance)
			image.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	image.generate_mipmaps()
	_made[key] = ImageTexture.create_from_image(image)
	return _made[key]
