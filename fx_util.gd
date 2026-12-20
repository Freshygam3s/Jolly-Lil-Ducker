class_name FxUtil
extends RefCounted
## Small helpers shared by the grenade effects.


## Billboard quad with a soft round texture, for particles.
## hardness: 0.5 = crisp dot (snow flakes), 0.05 = puffy blob (smoke / mist).
## fade_near_surfaces: soft particles, so big puffs don't cut hard lines into the floor.
static func soft_quad(size: float, tint: Color, hardness: float, fade_near_surfaces := false) -> QuadMesh:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, hardness, 1.0])
	g.colors = PackedColorArray([Color.WHITE, Color.WHITE, Color(1, 1, 1, 0)])

	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true # lets a color ramp control alpha
	mat.albedo_texture = tex
	mat.albedo_color = tint
	if fade_near_surfaces:
		mat.proximity_fade_enabled = true
		mat.proximity_fade_distance = 0.8

	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	q.material = mat
	return q


## First piece of the map between two points, {} if there's none. Players, dummies and
## globes don't count.
static func map_between(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var exclude: Array[RID] = []
	while true:
		query.exclude = exclude
		var result := space.intersect_ray(query)
		if result.is_empty() or result.collider is StaticBody3D and not result.collider.has_method("take_damage"):
			return result
		exclude.append(result.rid)
	return {}


## Scale-over-lifetime curve from (time 0..1, value) points.
static func curve(points: Array, max_value := 2.0) -> CurveTexture:
	var c := Curve.new()
	c.max_value = max_value
	for pt in points:
		c.add_point(pt)
	var t := CurveTexture.new()
	t.curve = c
	return t


## Single-color color ramp where only the alpha changes over the particle's life.
static func alpha_ramp(color: Color, offsets: PackedFloat32Array, alphas: PackedFloat32Array) -> GradientTexture1D:
	var g := Gradient.new()
	g.offsets = offsets
	var cols := PackedColorArray()
	for a in alphas:
		cols.append(Color(color.r, color.g, color.b, a))
	g.colors = cols
	var t := GradientTexture1D.new()
	t.gradient = g
	return t


## One burst of red and white candy bits. Add it to the tree, set its position and
## direction, then set emitting = true. Removes itself when it's done.
static func candy_crumbs(amount: int) -> CPUParticles3D:
	var colors := Gradient.new()
	colors.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	colors.offsets = PackedFloat32Array([0.0, 0.5])
	colors.colors = PackedColorArray([Color(0.85, 0.05, 0.08), Color.WHITE])

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	var bit := BoxMesh.new()
	bit.size = Vector3(0.009, 0.006, 0.007)
	bit.material = mat

	var p := CPUParticles3D.new()
	p.mesh = bit
	p.amount = amount
	p.lifetime = 0.8
	p.one_shot = true
	p.explosiveness = 1.0
	p.local_coords = false
	p.spread = 50.0
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 1.1
	p.gravity = Vector3(0.0, -5.0, 0.0)
	p.angular_velocity_min = -400.0
	p.angular_velocity_max = 400.0
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.6
	p.color_initial_ramp = colors
	p.emitting = false
	p.finished.connect(p.queue_free)
	return p
