class_name HeadNod
extends SkeletonModifier3D
## Bends the duck's neck on top of whatever animation is playing. Add it as a
## child of the duck's Skeleton3D and tween `angle`.

## Radians, positive = head goes forward and down.
var angle := 0.0


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or is_zero_approx(angle):
		return
	var neck := skeleton.find_bone("neck_6")
	if neck < 0:
		neck = skeleton.find_bone("neck") # the white duck
	if neck < 0:
		return
	var pose := skeleton.get_bone_global_pose(neck)
	pose.basis = Basis(Vector3.RIGHT, -angle) * pose.basis
	skeleton.set_bone_global_pose(neck, pose)
