class_name Health
extends Node
## Hit points for whatever this node is a child of. It only does the counting;
## the parent decides what damage and dying actually mean.
##
## Multiplayer: only the owner of the player changes this (see player.gd).

signal changed(current: float, maximum: float)
signal damaged(amount: float)
signal died
signal revived

@export var max_health := 100.0

var current := 0.0


func _ready() -> void:
	current = max_health


func is_dead() -> bool:
	return current <= 0.0


func take_damage(amount: float) -> void:
	if is_dead() or amount <= 0.0:
		return
	var before := current
	current = maxf(current - amount, 0.0)
	changed.emit(current, max_health)
	damaged.emit(before - current)
	if is_dead():
		died.emit()


## Does nothing to the dead: use revive() for that.
func heal(amount: float) -> void:
	if is_dead() or amount <= 0.0:
		return
	current = minf(current + amount, max_health)
	changed.emit(current, max_health)


func revive() -> void:
	current = max_health
	changed.emit(current, max_health)
	revived.emit()
