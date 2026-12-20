class_name WeaponData
extends Resource
## One weapon slot. WeaponManager builds the snow globes, the candy cane and the
## launchers for you, but you can also make these in the editor
## (right-click in FileSystem -> New Resource -> WeaponData) for other weapons.

@export var display_name := "Weapon"
@export var model: PackedScene
@export var is_grenade := true
@export var grenade_kind: Grenade.Kind = Grenade.Kind.ICE_MOLOTOV
@export var ammo := 5
@export var max_ammo := 5
@export var throw_speed := 40.0
## Seconds after a throw before you can do anything else (and the next one appears).
@export var cooldown := 0.8

@export_group("Getting it")
## What it costs in the buy menu (buy_menu.gd). 0 = not for sale.
@export var price := 0
## You don't have it until you buy it, and it's gone again once it has been shot empty.
@export var start_empty := false
## One of the things you can randomly get for kills, see count_kill() in weapon_manager.gd.
@export var random_reward := false
## Shown in the middle of the buy menu. Keep the lines short.
@export_multiline var description := ""
## Turns the model for its picture in the buy menu.
@export var icon_rotation_degrees := Vector3.ZERO
## Set when the game starts: the reserve a new one comes with.
var full_reserve := 0

## Every weapon has its own numbers. For the built-in weapons they are set at the
## top of weapon_manager.gd, so change them there.
@export_group("Damage")
## Body damage. For the ice molotov: damage per second to anyone standing in the ice.
@export var damage := 0.0
## Damage when it hits the head. Not used by the ice, which has no head hits.
@export var head_damage := 0.0
## The same two numbers for the shards of a weapon that shoots.
@export var shard_damage := 0.0
@export var shard_head_damage := 0.0
## Right click from behind. Always this much, wherever it lands.
@export var backstab_damage := 0.0

@export_group("Shards")
## If set, attack shoots these (hold to keep firing). `ammo` is what's in the
## magazine and `max_ammo` is the magazine size. When the magazine and the reserve
## are both empty the weapon turns into its sharp model if it has one, see Melee.
@export var shard_model: PackedScene
## Shards left outside the magazine.
@export var reserve := 0
@export var reload_time := 1.2
## Has to be a good deal faster than throw_speed, or thrown globes can't be shot down.
@export var shard_speed := 80.0
## Seconds between shots.
@export var fire_interval := 0.3
## Where they come out, in model units from the hand.
@export var muzzle := Vector3.ZERO
## How hard it kicks back. 1 = like the candy cane.
@export var kick := 1.0

@export_group("Launcher")
## For weapons that shoot something else than shards. It flies in an arc, and
## `shard_model` (with a radius of 1) is what it looks like.
@export var shot_kind := LauncherShot.Kind.NONE
## How fast it drops, in m/s2. 9.8 = like everything else.
@export var shot_gravity := 9.8
## How thick it is, in metres. Bigger = easier to hit with.
@export var shot_radius := 0.07
## Anyone it hits moves this much slower (0.7 = at 70% speed) for `slow_time` seconds.
@export var slow := 1.0
@export var slow_time := 0.0
## Explodes: damage to everyone else close by, less towards the edge. Also to yourself!
@export var blast_damage := 0.0
@export var blast_radius := 0.0

@export_group("Melee")
## Attack stabs instead of throwing (set is_grenade to false).
@export var is_melee := false
## How far the stab reaches, in metres.
@export var reach := 1.4
## If set, the tip gets bitten off and the weapon becomes this model: once the
## shards are gone, or on the first attack if it has no shards.
@export var sharp_model: PackedScene
@export var sharp_center := Vector3.ZERO
@export var sharp_rotation_degrees := Vector3.ZERO
## Changes while playing: has the tip been bitten off yet?
var sharpened := false

@export_group("Viewmodel")
## Offset from the Hand node.
@export var hold_position := Vector3.ZERO
@export var hold_rotation_degrees := Vector3.ZERO
## The globe is ~2 units wide in the model, so 0.12 gives a ~24 cm globe.
@export var hold_scale := 0.12
## Point of the model that sits on the hand (globe centre for the snow globes).
@export var hold_center := Vector3.ZERO
