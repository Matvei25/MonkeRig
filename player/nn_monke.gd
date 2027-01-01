extends Node3D
## A monke that walks on its hands, driven by the evolved MLP from the gorilla-nn project.
## Only the brain is reused (net weights + the hand-walking physics); the body is our MonkeAvatar
## whose IK arms follow the simulated hands. This is the only bot in the game: moods, slaps and
## grabbing live here too — bots.gd just spawns a swarm of them.

enum Mode { WANDER, FOLLOW, FLEE, DANCE, SPIN, HOP }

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
const GRAV := 12.0
const BODY_C := Vector3(0, 0.35, 0)

@export var bot_name := "Нейро-монки"
@export var fur_color := Color(0.55, 0.72, 1.0)
@export var start_mode := -1  # -1 = random

var net: RefCounted
var avatar: MonkeAvatar
var vel := Vector3.ZERO
var yaw := 0.0
var t := 0.0
var hands: Array = [Vector3.ZERO, Vector3.ZERO]
var attached: Array = [false, false]
var target := Vector3.ZERO
var obstacles: Array = []  # [Vector2(x, z), radius]

var mode: int = Mode.WANDER
var slap_t := -99.0
var hop_next := 0.0

# knocked / thrown into the air
var air_t := 0.0
var air_y := 0.0
var air_v := Vector3.ZERO
var air_spin := 0.0

# grab state per hand
var _held: Array = [false, false]
var _off: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _player


func _ready() -> void:
	add_to_group("grabbable")
	add_to_group("bot")
	var a: MonkeAvatar = load("res://player/monke_avatar.tscn").instantiate()
	a.fur_color = fur_color
	add_child(a)
	avatar = a
	avatar.set_name_tag(bot_name)
	net = NET_SCRIPT.load_json(WEIGHTS)
	if net == null:
		push_warning("NN monke: no weights at " + WEIGHTS)
		net = NET_SCRIPT.new()
	obstacles = [
		[Vector2(-2.2, -3.0), 0.8], [Vector2(-3.3, -3.6), 0.8], [Vector2(-4.4, -4.6), 1.6],
		[Vector2(3.0, -5.0), 0.5], [Vector2(5.4, -5.0), 0.5], [Vector2(-5.0, 2.0), 0.5],
		[Vector2(0.0, 3.4), 1.3], [Vector2(-1.9, -1.2), 1.1]]
	if start_mode >= 0:
		mode = start_mode
	else:
		mode = randi() % Mode.size()
	hop_next = randf_range(1.5, 4.0)
	reset(global_position)


func reset(p: Vector3) -> void:
	position = Vector3(p.x, 0.0, p.z)
	yaw = 0.0
	rotation = Vector3.ZERO
	t = 0.0
	vel = Vector3.ZERO
	air_t = 0.0
	air_y = 0.0
	hands[0] = global_transform * Vector3(SIDE_X, 0.02, 0.45)
	hands[1] = global_transform * Vector3(-SIDE_X, 0.02, 0.45)
	attached[0] = true
	attached[1] = true
	_new_target()
	_pose()


func _get_player():
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	return _player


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
	if _held[0] or _held[1]:
		_pose_flail(dt)
		return
	if air_t > 0.0:
		_tumble(dt)
		return
	var pl = _get_player()
	var to_p := Vector3.ZERO
	var dist_p := 999.0
	if pl != null:
		to_p = pl.global_position - global_position
		to_p.y = 0.0
		dist_p = to_p.length()
	if t - slap_t < 5.0:
		mode = Mode.FLEE

	match mode:
		Mode.WANDER:
			if dist_p < 0.9 and randf() < dt * 0.25:
				target = position + to_p.normalized() * -3.0
		Mode.FOLLOW:
			if pl != null:
				if dist_p > 3.2:
					target = Vector3(pl.global_position.x, 0.0, pl.global_position.z)
				elif dist_p < 2.4:
					var d := to_p / maxf(dist_p, 0.01)
					target = position + Vector3(d.x, 0.0, d.z) * 3.0
		Mode.FLEE:
			if pl != null and dist_p < 2.8:
				var d := to_p / maxf(dist_p, 0.01)
				target = position + Vector3(d.x, 0.0, d.z) * 5.0
			elif t - slap_t > 5.0 and randf() < dt * 0.25:
				mode = Mode.WANDER
				_new_target()
		Mode.DANCE:
			_dance(dt)
			return
		Mode.SPIN:
			yaw += dt * 5.0
			rotation.y = yaw
		Mode.HOP:
			if pl != null and dist_p < 5.0:
				target = Vector3(pl.global_position.x, 0.0, pl.global_position.z)
			if t > hop_next:
				air_t = 0.55
				air_v = Vector3(vel.x, 4.2, vel.z)
				air_y = 0.01
				hop_next = t + randf_range(1.0, 2.5)
			if randf() < dt * 0.08:
				mode = Mode.WANDER

	_step(dt)
	_slap_check()
	_pose()


## The NN hand-walking step (same physics as the original port, plus a few moods on top).
func _step(dt: float) -> void:
	var to := target - global_position
	to.y = 0.0
	var flat := Vector3(to.x, 0.0, to.z)
	var dist := flat.length()
	if dist > 0.001 and mode != Mode.SPIN:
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
	if mode == Mode.WANDER and Vector3(target.x - position.x, 0.0, target.z - position.z).length() < CATCH_RADIUS:
		_new_target()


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


## Knocked or thrown up into the air: fly, spin, bounce, then get up.
func _tumble(dt: float) -> void:
	air_t -= dt
	air_spin += dt * 9.0
	air_v.y -= GRAV * dt
	position.x += air_v.x * dt
	position.z += air_v.z * dt
	air_y += air_v.y * dt
	if air_y <= 0.0:
		air_y = 0.0
		if air_v.y < -1.5:
			air_v.y = -air_v.y * 0.35
			air_v.x *= 0.6
			air_v.z *= 0.6
		else:
			air_v = Vector3.ZERO
	_collide()
	if air_t <= 0.0 and air_y <= 0.01:
		air_t = 0.0
		air_y = 0.0
		vel = Vector3(air_v.x, 0.0, air_v.z) * 0.5
		_slap_check()
	_pose()


func _slap_check() -> void:
	var pl = _get_player()
	if pl == null:
		return
	for i in 2:
		var hp: Vector3 = pl.loco.hand_pos[i]
		if hp.distance_to(global_position + BODY_C) > 0.6:
			continue
		var hv: Vector3 = pl._hand_vel[i]
		if hv.length() < 1.6:
			continue
		air_t = 0.6
		air_v = (hv * 0.9 + Vector3.UP * 1.6).limit_length(9.0)
		air_y = 0.02
		air_spin = 0.0
		slap_t = t
		mode = Mode.FLEE
		return


func _dance(dt: float) -> void:
	vel = vel.lerp(Vector3.ZERO, clampf(dt * 4.0, 0.0, 1.0))
	var pl = _get_player()
	if pl != null:
		var d: Vector3 = pl.global_position - global_position
		d.y = 0.0
		if d.length() > 0.05:
			yaw = lerp_angle(yaw, atan2(d.x, d.z), clampf(dt * 5.0, 0.0, 1.0))
	rotation = Vector3(0.0, yaw, 0.0)
	if randf() < dt * 0.15:
		mode = Mode.WANDER
		_new_target()
	_pose()


func _pose() -> void:
	var theta := yaw + PI  # the model faces -Z, the sim's forward is +Z
	var b := Basis(Vector3.UP, theta)
	if mode == Mode.DANCE:
		b = Basis(Vector3.UP, theta) * Basis(Vector3.RIGHT, sin(t * 6.0) * 0.25)
	elif air_t > 0.0:
		b = Basis(Vector3.UP, theta) * Basis(Vector3.RIGHT, air_spin)
	var head := Transform3D(b, Vector3(position.x, EYE_H + air_y, position.z))
	var h: Array[Transform3D] = [Transform3D(b, hands[0]), Transform3D(b, hands[1])]
	if mode == Mode.DANCE:
		var w := sin(t * 7.0)
		h = [Transform3D(b, Vector3(position.x, 0.55 + 0.25 * w, position.z) + b * Vector3(0.3, 0.0, 0.2)),
			Transform3D(b, Vector3(position.x, 0.55 - 0.25 * w, position.z) + b * Vector3(-0.3, 0.0, 0.2))]
	avatar.pose(head, h, [[0.6, 0.3, 0.2], [0.6, 0.3, 0.2]])


func _pose_flail(_dt: float) -> void:
	var theta := yaw + PI
	var b := Basis(Vector3.UP, theta)
	var p := global_position
	var head := Transform3D(b, Vector3(p.x, EYE_H + p.y, p.z))
	var w := sin(t * 14.0)
	var h: Array[Transform3D] = []
	for i in 2:
		var sx := 0.32 if i == 0 else -0.32
		var hp := Vector3(p.x, p.y + 0.55 + 0.2 * (w if i == 0 else -w), p.z) + b * Vector3(sx, 0.0, 0.2)
		h.append(Transform3D(b, hp))
	avatar.pose(head, h, [[0.8, 0.4, 0.3], [0.8, 0.4, 0.3]])


## --- grabbable API (called by MonkePlayer) ----------------------------------------------------

func try_grab(hand: int, at: Vector3, _aim: Basis) -> bool:
	if _held[hand] or air_t > 0.0:
		return false
	if (global_position + BODY_C).distance_to(at) > 0.95:
		return false
	_held[hand] = true
	_off[hand] = global_position - at
	vel = Vector3.ZERO
	slap_t = t
	mode = Mode.FLEE
	return true


func drag_grab(hand: int, target_pos: Vector3, dt: float) -> void:
	var goal := target_pos + _off[hand]
	var v := (goal - global_position) / maxf(dt, 0.001)
	position = Vector3(goal.x, 0.0, goal.z)
	global_position = goal
	vel = Vector3(v.x, 0.0, v.z).limit_length(12.0)


func release_grab(hand: int) -> void:
	_held[hand] = false
	if _held[0] or _held[1]:
		return
	var pl = _get_player()
	if pl != null:
		air_v = (pl._hand_vel[hand] * 1.15 + Vector3.UP * 0.8).limit_length(11.0)
	air_t = 0.9
	air_y = maxf(global_position.y - position.y, 0.01)
	air_spin = 0.0
	slap_t = t
	mode = Mode.FLEE
