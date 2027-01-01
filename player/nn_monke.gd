extends Node3D
## Monke bot driven by the perceptron from gorilla-nn (assets/nn/walk_net.json,
## 17 → 16 → 16 → 4, tanh): its four outputs ARE the limbs — forward/up targets for
## each hand. The hands go exactly where the net points them; the body is a small free
## physics mass (gravity, pull toward planted hands, leaping, knockbacks). Running,
## jumping and brawling all come out of the hand physics + contact, not animation.
## A thin steering layer only feeds the net a target (chase a bot when aggressive,
## run away when scared, wander otherwise) and lets hand swings count as punches.

const NET_SCRIPT := preload("res://player/nn_net.gd")
const WEIGHTS := "res://assets/nn/walk_net.json"
const BRAIN_SHAPE := [17, 32, 32, 4]  # большой мозг: 17 → 32 → 32 → 4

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
const EYE_H := 0.606
const GRAV := 13.0
const JUMP_V := 5.2
const LEAP_UP := 0.55   # net commands both hands higher than this → leap
const BODY_C := Vector3(0, 0.35, 0)
const HIT_SPEED := 2.2

@export var bot_name := "Нейро-монки"
@export var fur_color := Color(0.55, 0.72, 1.0)
@export var aggression := 0.55  # >0.5 — лезет драться с другими ботами

var net: RefCounted
var avatar: MonkeAvatar
var vel := Vector3.ZERO
var yaw := 0.0
var t := 0.0
var grounded := true
var hands: Array = [Vector3.ZERO, Vector3.ZERO]
var prev_hands: Array = [Vector3.ZERO, Vector3.ZERO]
var hand_vel: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var attached: Array = [false, false]
var target := Vector3.ZERO
var obstacles: Array = []  # [Vector2(x, z), radius]

var scared_t := 0.0
var airborne := false
var air_spin := 0.0
var air_spin_speed := 0.0
var _hit_cd := 0.0
var _last_pet := -99.0
var _brain_out: Array = [0.0, 0.0, 0.0, 0.0]

# grabbed by the player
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
	# большой мозг 17→32→32→4, выращенный из обученного walk_net, у каждого своя мутация
	net = NET_SCRIPT.load_expanded(WEIGHTS, BRAIN_SHAPE)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var wild := rng.randf_range(0.08, 0.45)
	net.mutate(rng, wild, rng.randf_range(0.2, 0.7))
	if rng.randf() < 0.25:
		net.mutate(rng, 0.9, 1.2)  # изредка совсем слетевший мозг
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
	airborne = false
	air_spin = 0.0
	air_spin_speed = 0.0
	scared_t = 0.0
	rotation = Vector3(0.0, yaw, 0.0)
	hands[0] = global_transform * Vector3(SIDE_X, 0.02, 0.45)
	hands[1] = global_transform * Vector3(-SIDE_X, 0.02, 0.45)
	prev_hands[0] = hands[0]
	prev_hands[1] = hands[1]
	attached[0] = true
	attached[1] = true
	_new_target()
	_pose()


func _get_player():
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	return _player


func _nearest_bot(max_d := 12.0) -> Node3D:
	var best: Node3D = null
	var best_d := max_d
	for b in get_tree().get_nodes_in_group("bot"):
		if b == self:
			continue
		var d: float = b.global_position.distance_to(global_position)
		if d < best_d:
			best_d = d
			best = b
	return best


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


## 17 inputs: where the target is, our velocity, where the hands are, clock.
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
	if scared_t > 0.0:
		scared_t -= dt
	_hit_cd -= dt

	if _held[0] or _held[1]:
		_pose_flail()
		return

	_steer()

	# --- the perceptron decides where each hand goes (its 4 outputs = 2 hands x fwd/up) ---
	var to := target - global_position
	to.y = 0.0
	var flat := Vector3(to.x, 0.0, to.z)
	var dist := flat.length()
	if dist > 0.001:
		yaw = lerp_angle(yaw, atan2(flat.x, flat.z), clampf(dt * 5.0, 0.0, 1.0))
	rotation = Vector3(0.0, yaw, 0.0)

	_brain_out = net.forward(sense(flat, dist))
	var goals: Array[Vector3] = []
	for i in 2:
		var fwd := float(_brain_out[i * 2]) * MAX_FWD
		var up := (float(_brain_out[i * 2 + 1]) * 0.5 + 0.5) * MAX_UP
		var side := SIDE_X if i == 0 else -SIDE_X
		goals.append(global_transform * Vector3(side, up + position.y, fwd))

	# both hands thrown high at once = a leap (decided by the net, not by us)
	if grounded and not airborne and goals[0].y > position.y + LEAP_UP and goals[1].y > position.y + LEAP_UP:
		vel.y = JUMP_V
		grounded = false
		airborne = true
		air_spin = 0.0
		air_spin_speed = randf_range(-6.0, 6.0)
		attached[0] = false
		attached[1] = false

	for i in 2:
		if attached[i]:
			if goals[i].y > 0.30 + position.y:
				attached[i] = false
		else:
			var delta: Vector3 = goals[i] - hands[i]
			var l := delta.length()
			if l > 0.001:
				hands[i] += delta / l * minf(l, HAND_SPEED * dt)
			hands[i].y = maxf(hands[i].y, 0.0)
			if position.y <= 0.01 and hands[i].y <= GROUND_Y and goals[i].y <= 0.12:
				hands[i].y = 0.0
				attached[i] = true

	# --- body pulled toward the planted hands (that is the walking) ---
	var accel := Vector3.ZERO
	for i in 2:
		if attached[i]:
			var d := Vector3(hands[i].x - position.x, 0.0, hands[i].z - position.z)
			var dd := d.length()
			if dd > REST_DIST:
				accel += d / dd * PULL_ACCEL * clampf((dd - REST_DIST) / 0.5, 0.0, 1.0)
	vel.x += accel.x * dt
	vel.z += accel.z * dt
	vel *= exp(-FRICTION * dt)

	# --- gravity, leap flight, knockbacks ---
	if not grounded:
		vel.y -= GRAV * dt
		air_spin += air_spin_speed * dt
	position.x += vel.x * dt
	position.z += vel.z * dt
	position.y += vel.y * dt
	if position.y <= 0.0:
		position.y = 0.0
		if vel.y < -3.0:
			vel.y = -vel.y * 0.25
			attached[0] = false
			attached[1] = false
		else:
			vel.y = 0.0
			grounded = true
			airborne = false
			air_spin = 0.0
			air_spin_speed = 0.0
	else:
		grounded = false

	var sp := Vector2(vel.x, vel.z).length()
	if sp > SPEED * 1.6:
		vel.x *= SPEED * 1.6 / sp
		vel.z *= SPEED * 1.6 / sp
	_collide()

	# --- hand velocities → punches on other bots ---
	for i in 2:
		hand_vel[i] = (hands[i] - prev_hands[i]) / dt
		prev_hands[i] = hands[i]
	if _hit_cd <= 0.0:
		for i in 2:
			if hand_vel[i].length() < HIT_SPEED:
				continue
			for b in get_tree().get_nodes_in_group("bot"):
				if b == self or not is_instance_valid(b) or not b.has_method("be_hit"):
					continue
				if hands[i].distance_to(b.global_position + BODY_C + Vector3(0, b.position.y, 0)) < 0.6:
					b.be_hit(hand_vel[i] * 0.75 + Vector3.UP * 1.4, self)
					net.reinforce(0.05)   # награда: удар попал
					_hit_cd = 0.45
					break
			if _hit_cd > 0.0:
				break

	_slap_check()
	_pose()


## Target for the net: chase a bot when aggressive, flee when scared, else wander.
func _steer() -> void:
	if scared_t > 0.0:
		var pl = _get_player()
		var from := Vector3.ZERO
		if pl != null:
			from = pl.global_position - global_position
		from.y = 0.0
		if from.length() > 0.01:
			target = position + Vector3(-from.x, 0.0, -from.z) / from.length() * 6.0
		return
	var foe := _nearest_bot()
	if aggression > 0.5 and foe != null:
		target = Vector3(foe.global_position.x, 0.0, foe.global_position.z)
		return
	if Vector3(target.x - position.x, 0.0, target.z - position.z).length() < CATCH_RADIUS:
		_new_target()


func _slap_check() -> void:
	var pl = _get_player()
	if pl == null:
		return
	for i in 2:
		var hp: Vector3 = pl.loco.hand_pos[i]
		if hp.distance_to(global_position + BODY_C + Vector3(0, position.y, 0)) > 0.62:
			continue
		var hv: Vector3 = pl._hand_vel[i]
		if hv.length() < 1.6:
			# рука рядом, но без удара — погладили: награда, настроение вверх
			if net != null and t - _last_pet > 0.6:
				_last_pet = t
				net.reinforce(0.06)
				scared_t = 0.0
			continue
		be_hit(hv * 0.9 + Vector3.UP * 1.6, pl)
		return


func be_hit(impulse: Vector3, _from) -> void:
	if _held[0] or _held[1]:
		return
	vel = impulse.limit_length(11.0)
	vel.y = maxf(vel.y, 0.0)
	grounded = false
	airborne = true
	air_spin = 0.0
	air_spin_speed = randf_range(-8.0, 8.0)
	scared_t = 3.0
	attached[0] = false
	attached[1] = false
	if net != null:
		net.reinforce(-0.08)  # наказание: получил по башке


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


func _pose() -> void:
	var theta := yaw + PI  # the model faces -Z, the sim's forward is +Z
	var b := Basis(Vector3.UP, theta)
	if airborne:
		b = Basis(Vector3.UP, theta) * Basis(Vector3.RIGHT, air_spin)
	var head := Transform3D(b, Vector3(position.x, EYE_H + position.y, position.z))
	var h: Array[Transform3D] = [
		Transform3D(b, hands[0] + Vector3(0, position.y, 0)),
		Transform3D(b, hands[1] + Vector3(0, position.y, 0))]
	avatar.pose(head, h, [[0.6, 0.3, 0.2], [0.6, 0.3, 0.2]])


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
	if _held[hand] or airborne:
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
		be_hit(pl._hand_vel[hand] * 1.15 + Vector3.UP * 0.8, pl)
	vel = vel.limit_length(11.0)
	scared_t = 3.0
