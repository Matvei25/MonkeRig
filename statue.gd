extends Node3D
## The second monke is a ragdoll: torso + two bones per arm, real rigid bodies with joints.
## Grab any part with a hand (grip in VR, hold E on PC), carry it, throw it.
## The avatar just follows the bodies with the existing IK.

@onready var avatar: MonkeAvatar = $MonkeAvatar

const TORSO_R := 0.16
const TORSO_H := 0.62
const TORSO_Y := 0.33
const ARM_R := 0.06
const GRAB_RADIUS := 0.34
const MAX_DRAG_SPEED := 14.0
const LOOSE_MAT: PhysicsMaterial = preload("res://player/loose_body.tres")

var _bodies: Array[RigidBody3D] = []
var _torso: RigidBody3D
var _upper: Array[RigidBody3D] = []
var _fore: Array[RigidBody3D] = []
var _fore_h: Array[float] = [0.0, 0.0]
var _held: Array = [null, null]  # rigid body held per hand
var _grab_local: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]


func _ready() -> void:
	add_to_group("grabbable")
	_build()


func _rest_off(sk: Skeleton3D, s: float, bone: String) -> Vector3:
	return sk.get_bone_global_rest(sk.find_bone(bone)).origin * s


func _make_body(parent: Node, shape: Shape3D, mass: float, pos: Vector3, bas := Basis.IDENTITY) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.collision_layer = 1
	b.collision_mask = 1
	b.add_to_group("loose_body")
	b.mass = mass
	b.linear_damp = 0.15
	b.angular_damp = 1.2
	b.can_sleep = true
	var cs := CollisionShape3D.new()
	cs.shape = shape
	b.add_child(cs)
	parent.add_child(b)
	b.global_transform = Transform3D(bas, pos)
	_bodies.append(b)
	return b


func _joint(parent: Node, a: RigidBody3D, b: RigidBody3D, pos: Vector3, swing_deg: float, twist_deg: float) -> void:
	var j := ConeTwistJoint3D.new()
	j.swing_span = deg_to_rad(swing_deg)
	j.twist_span = deg_to_rad(twist_deg)
	j.softness = 0.9
	j.relaxation = 1.0
	parent.add_child(j)
	j.global_position = pos
	j.node_a = j.get_path_to(a)
	j.node_b = j.get_path_to(b)


func _build() -> void:
	var sk := avatar.skeleton
	var s: float = absf(avatar.model.scale.x)
	var b := global_transform.basis.orthonormalized()
	var origin := global_position
	var ground_y := _ground_below(origin + Vector3.UP * 0.4)
	var down := Vector3.DOWN

	# Arms hang straight down at rest (rest pose of the joints = hanging), but the arms are
	# longer than the torso is high, so the whole ragdoll starts lifted and settles onto its hands.
	var sides: Array = []
	var lift := 0.0
	for i in 2:
		var side := "L" if i == 0 else "R"
		var up := _rest_off(sk, s, "UpperArm." + side)
		var lo := _rest_off(sk, s, "LowerArm." + side)
		var ha := _rest_off(sk, s, "Hand." + side)
		var upper_len := up.distance_to(lo)
		var fh := lo.distance_to(ha) + 0.16  # + the hand itself
		var shoulder := origin + b * up
		lift = maxf(lift, ground_y + 0.04 - (shoulder.y - upper_len - fh))
		sides.append([shoulder, upper_len, fh])
	var up_off := Vector3(0, lift, 0)

	var cap := CapsuleShape3D.new()
	cap.radius = TORSO_R
	cap.height = TORSO_H
	_torso = _make_body(self, cap, 1.3, origin + b * Vector3(0, TORSO_Y, 0) + up_off)

	for i in 2:
		var shoulder: Vector3 = sides[i][0] + up_off
		var upper_len: float = sides[i][1]
		var fh: float = sides[i][2]
		var elbow := shoulder + down * upper_len

		var uc := CapsuleShape3D.new()
		uc.radius = ARM_R
		uc.height = maxf(upper_len + ARM_R * 2.0, ARM_R * 2.02)
		var up_body := _make_body(self, uc, 0.30, shoulder + down * upper_len * 0.5)

		var fc := CapsuleShape3D.new()
		fc.radius = ARM_R + 0.015
		fc.height = maxf(fh, (ARM_R + 0.015) * 2.02)
		var fore_body := _make_body(self, fc, 0.25, elbow + down * fh * 0.5)
		_fore_h[i] = fh

		up_body.add_collision_exception_with(_torso)
		fore_body.add_collision_exception_with(up_body)
		fore_body.add_collision_exception_with(_torso)
		_joint(self, _torso, up_body, shoulder, 55.0, 40.0)
		_joint(self, up_body, fore_body, elbow, 80.0, 30.0)
		_upper.append(up_body)
		_fore.append(fore_body)

	_pose()


func _ground_below(at: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 3.0)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit["position"].y if not hit.is_empty() else global_position.y


func _process(_dt: float) -> void:
	_pose()


func _pose() -> void:
	var s: float = absf(avatar.model.scale.x)
	var tp := _torso.global_position
	var yaw := _torso.global_transform.basis.get_euler().y
	var eye := tp + Vector3(0, avatar.EYE.y * s - TORSO_Y, 0)
	var head := Transform3D(Basis(Vector3.UP, yaw), eye)
	var hands: Array[Transform3D] = []
	for i in 2:
		var f := _fore[i]
		var tf := f.global_transform
		var finger_dir := (tf.basis * Vector3.DOWN).normalized()  # capsule's -Y is the hand end
		var z := -finger_dir
		var x := Vector3.UP.cross(z)
		if x.length_squared() < 1e-4:
			x = Vector3.RIGHT
		x = x.normalized()
		var y := z.cross(x)
		var palm := tf.origin + finger_dir * (_fore_h[i] * 0.5)
		hands.append(Transform3D(Basis(x, y, z), palm))
	avatar.pose(head, hands, [[0.35, 0.15, 0.2], [0.35, 0.15, 0.2]])


## Called by MonkePlayer while a hand touches it with grip down.
func try_grab(hand: int, at: Vector3, _aim: Basis) -> bool:
	if _held[hand] != null:
		return false
	var best: RigidBody3D = null
	var best_d := GRAB_RADIUS
	for body in _bodies:
		var d := body.global_position.distance_to(at)
		if d < best_d:
			best_d = d
			best = body
	if best == null:
		return false
	_held[hand] = best
	best.collision_layer = 2  # out of the hand-cast mask: a held body must not push the rig
	_grab_local[hand] = best.to_local(at)
	best.gravity_scale = 0.4
	best.sleeping = false
	return true


func drag_grab(hand: int, target: Vector3, dt: float) -> void:
	var body: RigidBody3D = _held[hand]
	if body == null or not is_instance_valid(body):
		return
	var goal := target - body.global_transform.basis * _grab_local[hand]
	var v := (goal - body.global_position) / maxf(dt, 0.001)
	body.linear_velocity = v.limit_length(MAX_DRAG_SPEED)
	body.angular_velocity *= 0.8
	body.sleeping = false


func release_grab(hand: int) -> void:
	var body: RigidBody3D = _held[hand]
	_held[hand] = null
	if body != null and is_instance_valid(body):
		if not (body in _held):  # the other hand (or nobody) still holds it
			body.collision_layer = 1
		body.gravity_scale = 1.0
		body.linear_velocity = body.linear_velocity.limit_length(12.0)
