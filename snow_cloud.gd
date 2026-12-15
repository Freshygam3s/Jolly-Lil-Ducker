class_name SnowCloud
extends Node3D
## ONE big solid snow cloud: a single lumpy, billowing dome that swells out from
## the impact point. You can't see through it, and it's filled with thick
## volumetric fog, so standing inside it is white in every direction. Snow falls
## around the outside. Needs Godot 4.1+ and the Forward+ renderer (for the fog).
##
## Gameplay hook: the node is in group "snow_cloud" (use it for AI line-of-sight
## checks), and bodies entering/leaving get enter_snow_cloud() / exit_snow_cloud()
## called if they have those methods.

@export var radius := 4.0
## Seconds the cloud stays solid before it thins out (fading takes ~3 more).
@export var duration := 12.0
@export var grow_time := 1.0
## Height compared to width (1 = a full ball, 0.6 = a flatter dome).
@export var squash := 0.6
## How lumpy the outline is.
@export_range(0.0, 0.4) var lumpiness := 0.12
## How thick the fog inside is. Higher = you see less far.
@export var fog_density := 5.0

const NOISE_CODE := """
float hash13(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float vnoise(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash13(i + vec3(0.0, 0.0, 0.0)), hash13(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
		f.z);
}
"""

# A unit sphere with noise pushing its surface in and out (lumpy outline),
# slow noise shading so it isn't flat white, and a soft rim.
const SHADER_CODE := """
shader_type spatial;
render_mode unshaded, CULL_MODE;

uniform vec3 tint : source_color = vec3(0.93, 0.96, 1.0);
uniform float lump = 0.12;
uniform float fade = 1.0;
varying vec3 lp;

""" + NOISE_CODE + """

void vertex() {
	vec3 p = VERTEX;
	float n = vnoise(p * 1.3 + vec3(0.0, TIME * 0.15, 0.0)) * 0.65
			+ vnoise(p * 2.9 - vec3(TIME * 0.1)) * 0.35;
	VERTEX = p * (1.0 + (n - 0.5) * lump * 2.0);
	lp = VERTEX;
}

void fragment() {
	float shade = vnoise(lp * 2.2 + vec3(TIME * 0.2, 0.0, 0.0));
	ALBEDO = mix(tint * 0.82, tint, shade);
	float rim = smoothstep(0.0, 0.45, abs(dot(normalize(NORMAL), normalize(VIEW))));
	ALPHA = clamp(rim * 1.4, 0.0, 1.0) * fade; // solid in the middle, soft right at the edge
}
"""

# The fog filling the cloud: white whatever the lighting (like the shell), with
# slowly drifting thicker and thinner patches.
const FOG_SHADER_CODE := """
shader_type fog;

uniform vec3 tint : source_color = vec3(0.93, 0.96, 1.0);
uniform float density = 5.0;
uniform float fade = 1.0;
""" + NOISE_CODE + """

void fog() {
	float edge = 1.0 - smoothstep(0.8, 1.0, length(UVW - vec3(0.5)) * 2.0);
	float n = vnoise(WORLD_POSITION * 1.2 + vec3(TIME * 0.25, TIME * 0.1, 0.0));
	DENSITY = density * edge * mix(0.7, 1.0, n) * fade;
	ALBEDO = vec3(0.0);
	// times DENSITY, otherwise thick fog comes out grey instead of white
	EMISSION = tint * mix(0.85, 1.0, n) * DENSITY;
}
"""

var _mat: ShaderMaterial      # the outside of the shell
var _back_mat: ShaderMaterial # the far wall, also what you see from inside
var _fog_mat: ShaderMaterial
var _fog: FogVolume
var _fog_env: Environment # only set if we are the ones who turned its fog on
var _cloud: MeshInstance3D
var _flakes: GPUParticles3D
var _area: Area3D


func _ready() -> void:
	add_to_group("snow_cloud")
	_build_cloud()
	_build_fog()
	_build_flakes()
	_build_area()
	get_tree().create_timer(duration).timeout.connect(_end)


func _build_cloud() -> void:
	# The far wall has to be drawn before the near one. With both in one material the
	# order is random, and where the far wall came out on top, anybody inside the cloud
	# showed up as a silhouette cut out of it.
	_mat = _shell_material("cull_back")
	_back_mat = _shell_material("cull_front")
	_back_mat.render_priority = -1
	_back_mat.next_pass = _mat

	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 64
	sphere.rings = 32
	sphere.material = _back_mat

	_cloud = MeshInstance3D.new()
	_cloud.mesh = sphere
	_cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# see-through things (like the glass of a snow globe) are sorted by distance: count
	# the cloud from its surface, not its middle, or a globe held inside shines through
	_cloud.sorting_offset = radius
	_cloud.extra_cull_margin = 2.0 # the lumps push the surface past the mesh's own bounds
	_cloud.scale = Vector3(0.05, 0.05 * squash, 0.05)
	add_child(_cloud)

	# swell out from the impact point; most of the ball sits above the floor
	var t := create_tween().set_parallel(true)
	t.tween_property(_cloud, "scale", Vector3(radius, radius * squash, radius), grow_time) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(_cloud, "position:y", radius * squash * 0.45, grow_time) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func _shell_material(cull_mode: String) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = SHADER_CODE.replace("CULL_MODE", cull_mode)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("lump", lumpiness)
	return mat


## Real volumetric fog inside the shell; it swells together with it.
func _build_fog() -> void:
	_enable_volumetric_fog()

	var shader := Shader.new()
	shader.code = FOG_SHADER_CODE
	_fog_mat = ShaderMaterial.new()
	_fog_mat.shader = shader
	_fog_mat.set_shader_parameter("density", fog_density)

	_fog = FogVolume.new()
	_fog.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
	_fog.material = _fog_mat
	_fog.size = Vector3.ONE * 0.1
	add_child(_fog)

	var t := create_tween().set_parallel(true)
	t.tween_property(_fog, "size", Vector3(radius, radius * squash, radius) * 2.0, grow_time) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	t.tween_property(_fog, "position:y", radius * squash * 0.45, grow_time) \
		.set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


## FogVolumes only show up while the map's Environment has volumetric fog on. If it
## is off, switch it on with no fog outside the clouds, and off again after the last one.
func _enable_volumetric_fog() -> void:
	var env := get_world_3d().environment
	if env == null:
		return
	if not env.volumetric_fog_enabled:
		env.set_meta("fog_before_cloud", [env.volumetric_fog_density, env.volumetric_fog_detail_spread])
		env.volumetric_fog_density = 0.0
		# low values make the fog layers near the camera metres thick, and then the
		# fog disappears when you stand close to the edge of the cloud
		env.volumetric_fog_detail_spread = 2.0
		env.volumetric_fog_enabled = true
	if env.has_meta("fog_before_cloud"):
		_fog_env = env


func _exit_tree() -> void:
	if _fog_env == null:
		return
	for cloud in get_tree().get_nodes_in_group("snow_cloud"):
		if cloud != self:
			return # another cloud still needs it
	_fog_env.volumetric_fog_enabled = false
	var before: Array = _fog_env.get_meta("fog_before_cloud")
	_fog_env.volumetric_fog_density = before[0]
	_fog_env.volumetric_fog_detail_spread = before[1]
	_fog_env.remove_meta("fog_before_cloud")


## Snow drifting down around and onto the cloud.
func _build_flakes() -> void:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	m.emission_ring_axis = Vector3.UP
	m.emission_ring_height = 0.5
	m.emission_ring_radius = radius * 1.1
	m.emission_ring_inner_radius = radius * 0.5
	m.direction = Vector3.DOWN
	m.spread = 15.0
	m.initial_velocity_min = 0.6
	m.initial_velocity_max = 1.4
	m.gravity = Vector3(0.0, -0.4, 0.0)
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 1.0
	m.turbulence_noise_scale = 2.0
	m.turbulence_influence_min = 0.05
	m.turbulence_influence_max = 0.2
	m.scale_min = 0.6
	m.scale_max = 1.3

	_flakes = GPUParticles3D.new()
	_flakes.amount = 250
	_flakes.lifetime = 3.0
	_flakes.process_material = m
	_flakes.draw_pass_1 = FxUtil.soft_quad(0.05, Color.WHITE, 0.5)
	_flakes.position.y = radius * squash * 1.5
	add_child(_flakes)


func _build_area() -> void:
	var height := radius * squash * 1.6
	_area = Area3D.new()
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = radius * 0.9
	cyl.height = height
	cs.shape = cyl
	cs.position.y = height * 0.5
	_area.add_child(cs)
	add_child(_area)

	_area.body_entered.connect(func(b: Node3D) -> void:
		if b.has_method("enter_snow_cloud"):
			b.enter_snow_cloud())
	_area.body_exited.connect(func(b: Node3D) -> void:
		if b.has_method("exit_snow_cloud"):
			b.exit_snow_cloud())


func _end() -> void:
	_flakes.emitting = false
	for b in _area.get_overlapping_bodies():
		if b.has_method("exit_snow_cloud"):
			b.exit_snow_cloud()
	_area.set_deferred("monitoring", false)

	# thin out, then clean up once the last flakes have landed
	var t := create_tween()
	t.tween_method(func(v: float) -> void:
		_mat.set_shader_parameter("fade", v)
		_back_mat.set_shader_parameter("fade", v)
		_fog_mat.set_shader_parameter("fade", v), 1.0, 0.0, 3.0)
	t.tween_interval(1.0)
	t.tween_callback(queue_free)
