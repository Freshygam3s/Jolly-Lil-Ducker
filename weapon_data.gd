class_name WeaponData
extends Resource
## One weapon slot. WeaponManager builds two grenade slots for you from the
## globe models, but you can also make these in the editor
## (right-click in FileSystem -> New Resource -> WeaponData) for other weapons.

@export var display_name := "Weapon"
@export var model: PackedScene
@export var is_grenade := true
@export var grenade_kind: Grenade.Kind = Grenade.Kind.ICE_MOLOTOV
@export var ammo := 3
@export var max_ammo := 5
@export var throw_speed := 14.0
## Seconds after a throw before you can do anything else (and the next one appears).
@export var cooldown := 0.8

@export_group("Viewmodel")
## Offset from the Hand node.
@export var hold_position := Vector3.ZERO
@export var hold_rotation_degrees := Vector3.ZERO
## The globe is ~2 units wide in the model, so 0.12 gives a ~24 cm globe.
@export var hold_scale := 0.12
## Point of the model that sits on the hand (globe centre for the snow globes).
@export var hold_center := Vector3.ZERO
