class_name TestDummy
extends StaticBody3D
## Wooden decoy duck for trying out weapons. It never dies and has no health bar:
## every hit just pops up a number with the damage it did.
## The hitbox is copied from Player.tscn when the game starts, so change it there
## (that's why the editor warns that this scene has no shape).
## Anything that calls take_damage() works (shards, stabs, ice).

const PLAYER_SCENE := preload("res://Player.tscn")

@export var wood_color := Color(0.72, 0.5, 0.3)
@export var number_color := Color(1.0, 0.85, 0.25)
## Height the numbers start at, in metres.
@export var number_height := 0.8


func _ready() -> void:
	_copy_player_hitbox()

	var wood := StandardMaterial3D.new()
	wood.albedo_color = wood_color
	wood.roughness = 0.9
	for mesh in $Visuals.find_children("*", "MeshInstance3D", true, false):
		mesh.material_override = wood


func _copy_player_hitbox() -> void:
	var player := PLAYER_SCENE.instantiate() # never enters the tree, so none of its code runs
	for shape in player.find_children("*", "CollisionShape3D", false):
		add_child(shape.duplicate())
	player.free()


## Hits are sent to every peer, so everybody sees the numbers.
func take_damage(amount: float) -> void:
	var number := Label3D.new()
	number.text = str(snappedf(amount, 0.1)).trim_suffix(".0")
	number.modulate = number_color
	number.outline_modulate = Color(0.1, 0.05, 0.0)
	number.font_size = 64
	number.outline_size = 20
	number.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	number.fixed_size = true # same size on screen from any distance
	number.pixel_size = 0.0008
	number.no_depth_test = true
	# spread them out a bit, so fast hits don't cover each other
	number.position = Vector3(randf_range(-0.25, 0.25), number_height + randf_range(-0.08, 0.08), 0.0)
	add_child(number)

	var t := number.create_tween().set_parallel(true)
	t.tween_property(number, "position:y", number.position.y + 0.5, 0.8) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	t.tween_property(number, "modulate:a", 0.0, 0.35).set_delay(0.45)
	t.tween_property(number, "outline_modulate:a", 0.0, 0.35).set_delay(0.45)
	t.chain().tween_callback(number.queue_free)
