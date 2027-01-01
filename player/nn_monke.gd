extends Node3D
## Monke bot with a perceptron brain (assets/nn/bot_brain.json, 16 → 4, tanh).
## The net sees the world (nearest bot, player, own velocity, ground, fear, rhythm)
## and outputs four numbers: move x, move z, jump, attack.
## Body is free: gravity, running, jumping, punching; washed by physics when hit or thrown.
## The avatar's IK just follows the animated hands. Grabbable by the player.

const NET_SCRIPT := preload("res://player/nn_net.gd")
const BRAIN := "res://assets/nn/bot_brain.json"

const RUN_SPEED := 4.2
const ACCEL := 28.0
const GRAV := 14.0
const JUMP_V := 5.4
const ARENA_HALF := 9.0
const BODY_RADIUS := 0.45
const EYE_H := 0.606
const BODY_C := Vector3(0, 0.35, 0)
const REACH := 1.15

@export var bot_name := "Нейро-монки"
@export var fur_color := Color(0.55, 0.72, 1.0)
@export var aggression := 0.6  # >0.5 — этот лезет драться

var net: RefCounted
var avatar: MonkeAvatar
var vel := Vector3.ZERO
var yaw := 0.0
var t := 0.0
var grounded := true
var jump_cd := 0.0
var attack_cd := 0.0
var attack_t := -1.0
var attack_arm := 0
var attack_foe: Node3D = null
var attack_done := false
var scared_t := 0.0
var obstacles: Array = []  # [Vector2(x, z), radius]
var run_phase := 0.0
var _brain_out: Array = [0.0, 0.0, 0.0, 0.0]

# knocked / thrown into the air (player slap, bot punch, release from grip)
var air_t := 0.0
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
	net = NET_SCRIPT.load_json(BRAIN)
	if net == null:
		push_warning("bot: no brain at " + BRAIN)
		net = NET_SCRIPT.new([16, 4])
	obstacles = [
		[Vector2(-2.2, -3.0), 0.8], [Vector2(-3.3, -3.6), 0.8], [Vector2(-4.4, -4.6), 1.6],
		[Vector2(3.0, -5.0), 0.5], [Vector2(5.4, -5.0), 0.5], [Vector2(-5.0, 2.0), 0.5],
		[Vector2(0.0, 3.4), 1.3], [Vector2(-1.9, -1.2), 1.1]]
	reset(global_position)


func reset(p: Vector3) -> void:
	position = Vector3(p.x, 0.0, p.z)
	vel = Vector3.ZERO
	yaw = randf_range(-PI, PI)
	t = randf_range(0.0, 5.0)
	grounded = true
	air_t = 0.0
	scared_t = 0.0
	attack_t = -1.0
	_pose()


func _get_player():
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	return _player


func _nearest_bot() -> Node3D:
	var best: Node3D = null
	var best_d := 13.0
	for b in get_tree().get_nodes_in_group("bot"):
		if b == self:
			continue
		var d: float = b.global_position.distance_to(global_position)
		if d < best_d:
			best_d = d
			best = b
	return best


func _sense(pl, foe) -> Array:
	var dp := Vector3.ZERO
	var dpd := 1.0
	if pl != null:
		dp = pl.global_position - global_position
		dp.y = 0.0
		dpd = dp.length()
		if dpd > 0.001:
			dp /= dpd
	var db := Vector3.ZERO
	var dbd := 1.0
	if foe != null:
		db = foe.global_position - global_position
		db.y = 0.0
		dbd = db.length()
		if dbd > 0.001:
			db /= dbd
	return [
		db.x, db.z, clampf(dbd, 0.0, 15.0) / 10.0,
		dp.x, dp.z, clampf(dpd, 0.0, 15.0) / 10.0,
		vel.x / RUN_SPEED, vel.z / RUN_SPEED,
		1.0 if grounded else 0.0,
		aggression,
		1.0 if scared_t > 0.0 else 0.0,
		sin(t * 2.6), cos(t * 2.6),
		position.y / 1.5,
		1.0 if (foe != null and dbd < REACH + 0.3 and aggression > 0.5) else 0.0,
		sin(t * 6.0),
	]


func _physics_process(dt: float) -> void:
	if dt <= 0.0:
		return
	t += dt
	if scared_t > 0.0:
		scared_t -= dt
	jump_cd -= dt
	attack_cd -= dt

	if _held[0] or _held[1]:
		_pose_flail()
		return
	if air_t > 0.0:
		_tumble(dt)
		return

	var pl = _get_player()
	var foe := _nearest_bot()
	_brain_out = net.forward(_sense(pl, foe))
	var mv := Vector2(float(_brain_out[0]), float(_brain_out[1]))
	var jump := float(_brain_out[2])
	var atk := float(_brain_out[3])

	# --- move: the perceptron's (x, z) is a desired direction ---
	var mag := mv.length()
	var want := Vector3.ZERO
	if mag > 0.12:
		want = Vector3(mv.x / mag, 0.0, mv.y / mag) * RUN_SPEED * clampf(mag * 1.4, 0.0, 1.0)
	var accel := (Vector3(want.x - vel.x, 0.0, want.z - vel.z) / maxf(dt, 0.001)).limit_length(ACCEL)
	var control := 1.0 if grounded else 0.3
	vel.x += accel.x * dt * control
	vel.z += accel.z * dt * control

	# --- jump ---
	if grounded and jump > 0.72 and jump_cd <= 0.0:
		vel.y = JUMP_V
		grounded = false
		jump_cd = 0.6

	# --- gravity ---
	if not grounded:
		vel.y -= GRAV * dt
	position += vel * dt
	if position.y <= 0.0:
		if not grounded and vel.y < -2.0:
			air_spin = 0.0
		position.y = 0.0
		vel.y = 0.0
		grounded = true
	_collide()

	# --- facing ---
	var face := want if grounded and mag > 0.15 else Vector3.ZERO
	if attack_t >= 0.0 and attack_foe != null and is_instance_valid(attack_foe):
		face = attack_foe.global_position - global_position
	if face.length() > 0.05:
		yaw = lerp_angle(yaw, atan2(face.x, face.z), clampf(dt * 8.0, 0.0, 1.0))
	rotation = Vector3(0.0, yaw, 0.0)

	# --- attack (punch) ---
	if attack_t >= 0.0:
		attack_t -= dt
		if not attack_done and attack_t < 0.22:
			attack_done = true
			_punch_hit(attack_foe)
		if attack_t < 0.0:
			attack_t = -1.0
			attack_foe = null
	elif atk > 0.66 and attack_cd <= 0.0 and scared_t <= 0.0 and foe != null:
		if global_position.distance_to(foe.global_position) < REACH + 0.35:
			attack_t = 0.38
			attack_cd = 0.85
			attack_done = false
			attack_arm = randi() % 2
			attack_foe = foe
		else:
			attack_cd = 0.25

	# --- run cycle speed ---
	var hs := Vector2(vel.x, vel.z).length()
	run_phase += dt * (4.5 + hs * 2.2) * (1.0 if grounded else 0.3)

	_slap_check()
	_pose()


func _punch_hit(foe: Node3D) -> void:
	if foe == null or not is_instance_valid(foe) or not foe.has_method("be_hit"):
		return
	var d: Vector3 = foe.global_position - global_position
	d.y = 0.0
	if d.length() > REACH + 0.25:
		return
	foe.be_hit(d.normalized() * 6.0 + Vector3.UP * 1.8, self)


## Someone (a bot or the player) smacked us.
func be_hit(impulse: Vector3, from: Node3D) -> void:
	if _held[0] or _held[1]:
		return
	air_t = 0.55
	air_v = impulse.limit_length(11.0)
	air_spin = 0.0
	scared_t = 3.5 if aggression < 0.7 else 0.5
	vel = Vector3.ZERO
	attack_t = -1.0
	attack_foe = null
	if from != null and is_instance_valid(from) and aggression > 0.5:
		attack_cd = 0.35


func _collide() -> void:
	var rr := Vector2(position.x, position.z).length()
	if rr > ARENA_HALF:
		var nn := Vector2(position.x, position.z) / rr
		position.x = nn.x * ARENA_HALF
		position.z = nn.y * ARENA_HALF
		var vn0 := vel.x * nn.x + vel.z * nn.y
		if vn0 > 0.0:
			vel.x -= nn.x * vn0
			vel.z -= nn.y * vn0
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


## Knocked / thrown into the air: fly, spin, land.
func _tumble(dt: float) -> void:
	air_t -= dt
	air_spin += dt * 10.0
	air_v.y -= GRAV * dt
	position += air_v * dt
	if position.y <= 0.0:
		position.y = 0.0
		if air_v.y < -2.5:
			air_v.y = -air_v.y * 0.35
			air_v.x *= 0.6
			air_v.z *= 0.6
		else:
			air_v = Vector3.ZERO
			air_t = minf(air_t, 0.05)
	_collide()
	if air_t <= 0.0 and position.y <= 0.01:
		air_t = 0.0
		grounded = true
		vel = Vector3(air_v.x, 0.0, air_v.z) * 0.5
		_slap_check()
	_pose()


func _slap_check() -> void:
	var pl = _get_player()
	if pl == null:
		return
	for i in 2:
		var hp: Vector3 = pl.loco.hand_pos[i]
		if hp.distance_to(global_position + BODY_C) > 0.62:
			continue
		var hv: Vector3 = pl._hand_vel[i]
		if hv.length() < 1.6:
			continue
		be_hit(hv * 0.9 + Vector3.UP * 1.6, pl)
		return


func _pose() -> void:
	var theta := yaw + PI  # the model faces -Z, our forward is +Z
	var b := Basis(Vector3.UP, theta)
	var bob := 0.0
	var h: Array[Transform3D] = []
	var p := Vector3(position.x, EYE_H + position.y, position.z)

	if air_t > 0.0:
		b = Basis(Vector3.UP, theta) * Basis(Vector3.RIGHT, air_spin)
		h = [Transform3D(b, position + Vector3(0.0, 0.75, 0.0) + b * Vector3(0.36, 0.0, 0.1)),
			Transform3D(b, position + Vector3(0.0, 0.75, 0.0) + b * Vector3(-0.36, 0.0, 0.1))]
		avatar.pose(Transform3D(b, p), h, [[0.8, 0.4, 0.3], [0.8, 0.4, 0.3]])
		return

	if attack_t >= 0.0:
		# swing one arm at the foe
		var k := 1.0 - clampf(attack_t / 0.38, 0.0, 1.0)  # 0..1
		var swing := sin(k * PI)
		var sx := 0.3 if attack_arm == 0 else -0.3
		var reach := 0.45 + 0.45 * swing
		h.append(Transform3D(b, position + Vector3(0.0, 0.5 + 0.1 * swing, 0.0) + b * Vector3(sx, 0.0, reach)))
		h.append(Transform3D(b, position + Vector3(0.0, 0.32, 0.0) + b * Vector3(-sx, 0.0, 0.15)))
		bob = 0.04 * swing
		avatar.pose(Transform3D(b, p + Vector3(0, bob, 0)), h, [[0.6, 0.3, 0.2], [0.6, 0.3, 0.2]])
		return

	if not grounded:
		# in the air: arms up and out
		h = [Transform3D(b, position + Vector3(0.0, 0.95, 0.0) + b * Vector3(0.34, 0.0, 0.05)),
			Transform3D(b, position + Vector3(0.0, 0.95, 0.0) + b * Vector3(-0.34, 0.0, 0.05))]
		avatar.pose(Transform3D(b, p), h, [[0.5, 0.25, 0.2], [0.5, 0.25, 0.2]])
		return

	if scared_t > 0.0 and Vector2(vel.x, vel.z).length() < 1.0:
		# cowering, hands over head
		var w := sin(t * 16.0) * 0.05
		h = [Transform3D(b, position + Vector3(0.0, 0.86 + w, 0.0) + b * Vector3(0.18, 0.0, 0.12)),
			Transform3D(b, position + Vector3(0.0, 0.86 - w, 0.0) + b * Vector3(-0.18, 0.0, 0.12))]
		bob = -0.05
		avatar.pose(Transform3D(b, p + Vector3(0, bob, 0)), h, [[0.9, 0.5, 0.4], [0.9, 0.5, 0.4]])
		return

	var hs := Vector2(vel.x, vel.z).length()
	if hs > 0.6:
		# gorilla gallop: both hands pound the ground in alternation
		var s := sin(run_phase)
		var s2 := sin(run_phase + PI)
		var lz := 0.35 + 0.30 * s
		var rz := 0.35 + 0.30 * s2
		var ly := 0.02 + 0.26 * maxf(0.0, s)
		var ry := 0.02 + 0.26 * maxf(0.0, s2)
		bob = 0.05 * absf(s)
		b = Basis(Vector3.UP, theta) * Basis(Vector3.RIGHT, -0.25 + 0.2 * absf(s))  # leaning forward
		h = [Transform3D(b, position + Vector3(0.0, ly, 0.0) + b * Vector3(0.26, 0.0, lz)),
			Transform3D(b, position + Vector3(0.0, ry, 0.0) + b * Vector3(-0.26, 0.0, rz))]
	else:
		# standing idle, swaying
		var sway := sin(t * 1.8) * 0.06
		h = [Transform3D(b, position + Vector3(0.0, 0.05, 0.0) + b * Vector3(0.27, 0.0, 0.30 + sway)),
			Transform3D(b, position + Vector3(0.0, 0.05, 0.0) + b * Vector3(-0.27, 0.0, 0.30 - sway))]
	avatar.pose(Transform3D(b, p + Vector3(0, bob, 0)), h, [[0.2, 0.1, 0.15], [0.2, 0.1, 0.15]])


func _pose_flail() -> void:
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
	return true


func drag_grab(hand: int, target_pos: Vector3, dt: float) -> void:
	var goal := target_pos + _off[hand]
	var v := (goal - global_position) / maxf(dt, 0.001)
	position = Vector3(goal.x, maxf(goal.y, 0.0), goal.z)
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
	scared_t = 3.5
	vel = Vector3.ZERO
