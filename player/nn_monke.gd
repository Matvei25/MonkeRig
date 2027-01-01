extends Node3D
## A monke that walks on its hands, driven by the evolved MLP from the gorilla-nn project.
## Only the brain is reused (net weights + the hand-walking physics); the body is our MonkeAvatar
## whose IK arms follow the simulated hands.

const NET_SCRIPT := preload("res://player/nn_net.gd")
const WEIGHTS := "res://assets/nn/walk_net.json"

const ARENA_HALF := 9.0
const SPEED := 4.5
const CATCH_RADIUS := 0.95
const HAND_SPEED := 7.0
const REST_DIST := 0.28
const PULL_ACCEL := 28.0
const FRICTION := 2.2
const MAX_UP := 0.75
const MAX_FWD := 0.6
const GROUND_Y := 0.08
const STEP_PERIOD := 1.0
const BODY_RADIUS := 0.45
const SIDE_X := 0.28
const EYE_H := 0.606  # avatar.EYE.y * model scale

var net: RefCounted
var avatar: MonkeAvatar
var vel := Vector3.ZERO
var yaw := 0.0
var t := 0.0
var hands: Array = [Vector3.ZERO, Vector3.ZERO]
var attached: Array = [false, false]
var target := Vector3.ZERO
var obstacles: Array = []  # [Vector2(x, z), radius]


func _ready() -> void:
	var a: MonkeAvatar = load("res://player/monke_avatar.tscn").instantiate()
	a.fur_color = Color(0.55, 0.72, 1.0)  # blue-ish so it reads as the brain monke
	add_child(a)
	avatar = a
	net = NET_SCRIPT.load_json(WEIGHTS)
	if net == null:
		push_warning("NN monke: no weights at " + WEIGHTS)
		net = NET_SCRIPT.new()
	obstacles = [
		[Vector2(-2.2, -3.0), 0.8], [Vector2(-3.3, -3.6), 0.8], [Vector2(-4.4, -4.6), 1.6],
		[Vector2(3.0, -5.0), 0.5], [Vector2(5.4, -5.0), 0.5], [Vector2(-5.0, 2.0), 0.5]]
	reset(global_position)


func reset(p: Vector3) -> void:
	position = Vector3(p.x, 0.0, p.z)
	yaw = 0.0
	rotation = Vector3.ZERO
	t = 0.0
	vel = Vector3.ZERO
	hands[0] = global_transform * Vector3(SIDE_X, 0.02, 0.45)
	hands[1] = global_transform * Vector3(-SIDE_X, 0.02, 0.45)
	attached[0] = true
	attached[1] = true
	_new_target()
	_pose()


func _new_target() -> void:
	for attempt in 24:
		var p := Vector3(randf_range(-ARENA_HALF, ARENA_HALF), 0.0, randf_range(-ARENA_HALF, ARENA_HALF))
		if Vector2(p.x - position.x, p.z - position.z).length() < 3.0:
			continue
		var ok := true
		for o in obstacles:
			if Vector2(p.x - o[0].x, p.z - o[0].y).length() < o[1] + 0.8:
				ok = false
				break
		if ok:
			target = p
			return
	target = Vector3(-position.x, 0.0, -position.z)


## 17 inputs, everything in body space, "forward" = where it looks (same layout the net was evolved on).
func sense(flat: Vector3, dist: float) -> Array:
	var inv := global_transform.basis.inverse()
	var d := inv * flat
	if d.length() > 0.001:
		d = d.normalized()
	var v := inv * vel
	var ang := atan2(d.z, d.x)
	var l: Vector3 = to_local(hands[0])
	var r: Vector3 = to_local(hands[1])
	return [
		d.x, d.z,
		clampf(dist, 0.0, 20.0) / 20.0,
		v.x / SPEED, v.z / SPEED,
		cos(2.0 * ang), sin(2.0 * ang),
		l.z, l.y, 1.0 if attached[0] else 0.0,
		r.z, r.y, 1.0 if attached[1] else 0.0,
		position.x / ARENA_HALF, position.z / ARENA_HALF,
		sin(TAU * t / STEP_PERIOD), cos(TAU * t / STEP_PERIOD),
	]


func _physics_process(dt: float) -> void:
	if dt <= 0.0:
		return
	t += dt
	var to := target - global_position
	var flat := Vector3(to.x, 0.0, to.z)
	var dist := flat.length()
	if dist > 0.001:
		yaw = lerp_angle(yaw, atan2(flat.x, flat.z), clampf(dt * 5.0, 0.0, 1.0))
	rotation = Vector3(0.0, yaw, 0.0)

	var out: Array = net.forward(sense(flat, dist))

	# hand commands: (forward, up) in body space
	for i in 2:
		var fwd := float(out[i * 2]) * MAX_FWD
		var up := (float(out[i * 2 + 1]) * 0.5 + 0.5) * MAX_UP
		var side := SIDE_X if i == 0 else -SIDE_X
		var goal: Vector3 = global_transform * Vector3(side, up, fwd)
		if attached[i]:
			if goal.y > 0.30:
				attached[i] = false
		else:
			var delta: Vector3 = goal - hands[i]
			var l := delta.length()
			if l > 0.001:
				hands[i] += delta / l * minf(l, HAND_SPEED * dt)
			hands[i].y = maxf(hands[i].y, 0.0)
			if hands[i].y <= GROUND_Y and goal.y <= 0.12:
				hands[i].y = 0.0
				attached[i] = true

	# body pulled toward the planted hands
	var accel := Vector3.ZERO
	for i in 2:
		if attached[i]:
			var d := Vector3(hands[i].x - position.x, 0.0, hands[i].z - position.z)
			var dd := d.length()
			if dd > REST_DIST:
				accel += d / dd * PULL_ACCEL * clampf((dd - REST_DIST) / 0.5, 0.0, 1.0)
	vel += accel * dt
	vel *= exp(-FRICTION * dt)
	var sp := Vector2(vel.x, vel.z).length()
	if sp > SPEED:
		vel.x *= SPEED / sp
		vel.z *= SPEED / sp
	position.x += vel.x * dt
	position.z += vel.z * dt
	position.y = 0.0
	_collide()
	if Vector3(target.x - position.x, 0.0, target.z - position.z).length() < CATCH_RADIUS:
		_new_target()
	_pose()


func _collide() -> void:
	for axis in [0, 2]:
		if position[axis] > ARENA_HALF:
			position[axis] = ARENA_HALF
			vel[axis] = 0.0
		elif position[axis] < -ARENA_HALF:
			position[axis] = -ARENA_HALF
			vel[axis] = 0.0
	for o in obstacles:
		var c: Vector2 = o[0]
		var r: float = o[1]
		var d := Vector2(position.x - c.x, position.z - c.y)
		var dd := d.length()
		if dd < r + BODY_RADIUS:
			if dd < 0.0001:
				d = Vector2.RIGHT
				dd = 1.0
			var n := d / dd
			position.x = c.x + n.x * (r + BODY_RADIUS)
			position.z = c.y + n.y * (r + BODY_RADIUS)
			var vn := vel.x * n.x + vel.z * n.y
			if vn < 0.0:
				vel.x -= n.x * vn
				vel.z -= n.y * vn


func _pose() -> void:
	var theta := yaw + PI  # the model faces -Z, the sim's forward is +Z
	var b := Basis(Vector3.UP, theta)
	var head := Transform3D(b, Vector3(position.x, EYE_H, position.z))
	var h: Array[Transform3D] = [Transform3D(b, hands[0]), Transform3D(b, hands[1])]
	avatar.pose(head, h, [[0.6, 0.3, 0.2], [0.6, 0.3, 0.2]])
