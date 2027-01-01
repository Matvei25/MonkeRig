extends Node3D
## Monke bot driven by its own perceptron (grown from gorilla-nn walk_net to
## 20 → 32 → 32 → 5, tanh). No roles, no steering: the net sees the nearest brother,
## the player, its velocity, hands and clock, and outputs the four hand targets
## (fwd/up each) plus its own turn. Bodies are free little physics masses — walking,
## leaping, brawling, herd habits all come out of that + reward/punishment.

const NET_SCRIPT := preload("res://player/nn_net.gd")
const WEIGHTS := "res://assets/nn/walk_net.json"
const BRAIN_SHAPE := [20, 32, 32, 5]  # 20 входов → 32 → 32 → 5 выходов (5-й — поворот)

const ARENA_HALF := 9.0
const SPEED := 4.5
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
const LEAP_UP := 0.55   # сеть просит обе руки выше этого → кандидат на прыжок
const LEAP_HANDS_UP := 0.5   # м — обе руки реально подняты (иначе прыжок «без рук»)
# инерция: ни руки, ни поворот, ни тяга тела не меняют скорость мгновенно
const TURN_SPEED := 4.5
const YAW_ACCEL := 12.0      # рад/с² — голова доворачивается, а не щёлкает
const HAND_ACCEL := 26.0     # м/с² — предел ускорения руки
const HAND_KP := 100.0       # 1/с² — PD-контроллер руки: жёсткость (ω ≈ 10)
const HAND_KD := 20.0        # 1/с — демпфирование, критическое = 2ω (без перелёта и болтанки)
const OUT_SMOOTH := 12.0     # 1/с — сглаживание выходов сети, чтобы цели рук не дёргались
const BODY_ACCEL_LERP := 10.0  # 1/с — тяга тела догоняет желаемую, а не прыгает
const LEAP_HOLD := 0.22      # с — обе руки вверху должны продержаться, чтобы «зарядить» прыжок
const LEAP_ACCEL := 45.0     # м/с² — взлёт набирает вертикальную скорость, а не телепортирует
const LEAP_TIME := 0.16
const SPIN_ACCEL := 40.0     # рад/с² — вращение в воздухе тоже раскручивается
const BOUNCE_TIME := 0.08    # с — отскок от пола набирает скорость, а не щёлкает
const WALL_DAMP := 14.0      # 1/с — скорость гасится о стену/ящик плавно
const BODY_C := Vector3(0, 0.35, 0)
const HIT_SPEED := 2.2

@export var bot_name := "Нейро-монки"
@export var fur_color := Color(0.55, 0.72, 1.0)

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
var hand_v: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]  # скорость руки (инерция)
var yaw_vel := 0.0
var _body_acc := Vector3.ZERO
var _leap_charge := 0.0
var _launch_t := 0.0
var _bounce_t := 0.0
var _bounce_acc := 0.0
var air_spin_target := 0.0
var obstacles: Array = []  # [Vector2(x, z), radius]

var scared_t := 0.0
var airborne := false
var air_spin := 0.0
var air_spin_speed := 0.0
var _hit_cd := 0.0
var _prev_vel := Vector3.ZERO
var _pen_t := 0.0
var _act_hist: Array = []      # подписи последних действий (для штрафа за повторение)
var _last_sig := -999.0
var _sig_same := 0
var _last_pet := -99.0
var _brain_out: Array = [0.0, 0.0, 0.0, 0.0]
var _out_s: Array = [0.0, 0.0, 0.0, 0.0, 0.0]   # сглаженные выходы сети (ими и управляем)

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
	air_spin_target = 0.0
	yaw_vel = 0.0
	_body_acc = Vector3.ZERO
	_leap_charge = 0.0
	_launch_t = 0.0
	_bounce_t = 0.0
	hand_v[0] = Vector3.ZERO
	hand_v[1] = Vector3.ZERO
	for k in 5:
		_out_s[k] = 0.0
	scared_t = 0.0
	rotation = Vector3(0.0, yaw, 0.0)
	hands[0] = global_transform * Vector3(SIDE_X, 0.02, 0.45)
	hands[1] = global_transform * Vector3(-SIDE_X, 0.02, 0.45)
	prev_hands[0] = hands[0]
	prev_hands[1] = hands[1]
	attached[0] = true
	attached[1] = true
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


## 20 inputs, всё относительно тела: где ближайший собрат, где игрок, своя скорость,
## руки, позиция на карте, часы.
func sense(foe, pl) -> Array:
	var inv := global_transform.basis.inverse()
	var db := Vector3.ZERO
	var dbd := 20.0
	if foe != null:
		db = foe.global_position - global_position
		db.y = 0.0
		dbd = db.length()
		if dbd > 0.001:
			db /= dbd
	var dp := Vector3.ZERO
	var dpd := 20.0
	if pl != null:
		dp = pl.global_position - global_position
		dp.y = 0.0
		dpd = dp.length()
		if dpd > 0.001:
			dp /= dpd
	var lb := inv * db
	var lp := inv * dp
	var v := inv * vel
	var ang_b := atan2(lb.z, lb.x)
	var ang_p := atan2(lp.z, lp.x)
	var l: Vector3 = to_local(hands[0])
	var r: Vector3 = to_local(hands[1])
	return [
		lb.x, lb.z, clampf(dbd, 0.0, 20.0) / 20.0,
		lp.x, lp.z, clampf(dpd, 0.0, 20.0) / 20.0,
		cos(2.0 * ang_b), sin(2.0 * ang_b),
		cos(2.0 * ang_p), sin(2.0 * ang_p),
		v.x / SPEED, v.z / SPEED,
		l.z, l.y, 1.0 if attached[0] else 0.0,
		r.z, r.y, 1.0 if attached[1] else 0.0,
		position.x / ARENA_HALF, position.z / ARENA_HALF,
		sin(TAU * t / STEP_PERIOD),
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

	# --- the perceptron decides everything: hands (4 outputs) + turn (5th) ---
	_brain_out = net.forward(sense(_nearest_bot(), _get_player()))
	# выходы сети сглаживаем: без этого цель руки прыгает каждый кадр и рука
	# быстро осциллирует туда-сюда вокруг неё
	var k_s := 1.0 - exp(-OUT_SMOOTH * dt)
	for k in 5:
		_out_s[k] = lerpf(float(_out_s[k]), float(_brain_out[k]), k_s)
	# угловая скорость с инерцией: разгоняется/гаснет с YAW_ACCEL
	yaw_vel = move_toward(yaw_vel, clampf(float(_out_s[4]), -1.0, 1.0) * TURN_SPEED, YAW_ACCEL * dt)
	yaw += yaw_vel * dt
	rotation = Vector3(0.0, yaw, 0.0)
	var goals: Array[Vector3] = []
	for i in 2:
		var fwd := float(_out_s[i * 2]) * MAX_FWD
		var up := (float(_out_s[i * 2 + 1]) * 0.5 + 0.5) * MAX_UP
		var side := SIDE_X if i == 0 else -SIDE_X
		goals.append(global_transform * Vector3(side, up + position.y, fwd))

	# Прыжок = обе руки реально задраны вверх (по самим рукам, а не по цели сети —
	# иначе бот отталкивался от пола, пока руки ещё внизу) и сеть держит их там
	# LEAP_HOLD — замах; затем подъём набирается с ускорением LEAP_ACCEL.
	var windup: bool = goals[0].y > position.y + LEAP_UP and goals[1].y > position.y + LEAP_UP \
		and hands[0].y - position.y > LEAP_HANDS_UP and hands[1].y - position.y > LEAP_HANDS_UP
	if grounded and not airborne:
		if windup:
			_leap_charge += dt
			if _leap_charge >= LEAP_HOLD:
				_leap_charge = 0.0
				_launch_t = LEAP_TIME
				grounded = false
				airborne = true
				air_spin = 0.0
				air_spin_target = randf_range(-6.0, 6.0)
				attached[0] = false
				attached[1] = false
				hand_v[0] = Vector3.ZERO
				hand_v[1] = Vector3.ZERO
		else:
			_leap_charge = maxf(0.0, _leap_charge - dt * 2.0)

	for i in 2:
		if attached[i]:
			if goals[i].y > 0.30 + position.y:
				attached[i] = false
				hand_v[i] = Vector3.ZERO
			continue
		var delta: Vector3 = goals[i] - hands[i]
		var l := delta.length()
		# рука — критически затухающая система (PD): тянется к цели по расстоянию
		# и тормозит по своей скорости. Без перелёта и звона туда-сюда.
		var a: Vector3 = delta * HAND_KP - hand_v[i] * HAND_KD
		if a.length() > HAND_ACCEL:
			a = a.normalized() * HAND_ACCEL
		hand_v[i] += a * dt
		if hand_v[i].length() > HAND_SPEED:
			hand_v[i] = hand_v[i].normalized() * HAND_SPEED
		hands[i] += hand_v[i] * dt
		hands[i].y = maxf(hands[i].y, 0.0)
		if position.y <= 0.01 and hands[i].y <= GROUND_Y and goals[i].y <= 0.12:
			hands[i].y = 0.0
			attached[i] = true
			hand_v[i] = Vector3.ZERO

	# --- body pulled toward the planted hands (that is the walking) ---
	var accel := Vector3.ZERO
	for i in 2:
		if attached[i]:
			var d := Vector3(hands[i].x - position.x, 0.0, hands[i].z - position.z)
			var dd := d.length()
			if dd > REST_DIST:
				accel += d / dd * PULL_ACCEL * clampf((dd - REST_DIST) / 0.5, 0.0, 1.0)
	# тяга тела тоже инерционна: желаемое ускорение не подаётся мгновенно
	_body_acc = _body_acc.lerp(accel, clampf(BODY_ACCEL_LERP * dt, 0.0, 1.0))
	vel.x += _body_acc.x * dt
	vel.z += _body_acc.z * dt
	vel *= exp(-FRICTION * dt)

	# --- gravity, leap flight, knockbacks ---
	if not grounded:
		if _launch_t > 0.0:
			_launch_t -= dt
			vel.y += LEAP_ACCEL * dt
		if _bounce_t > 0.0:
			_bounce_t -= dt
			vel.y += _bounce_acc * dt
		vel.y -= GRAV * dt
		air_spin_speed = move_toward(air_spin_speed, air_spin_target, SPIN_ACCEL * dt)
		air_spin += air_spin_speed * dt
	position.x += vel.x * dt
	position.z += vel.z * dt
	position.y += vel.y * dt
	if position.y <= 0.0:
		position.y = 0.0
		if vel.y < -3.0 and _bounce_t <= 0.0:
			# отскок: падение не обрезается — за BOUNCE_TIME скорость гасится
			# и уходит вверх с ускорением ~ BOUNCE_ACCEL (никакого скачка в кадре)
			_bounce_acc = -vel.y * 1.5 / BOUNCE_TIME
			_bounce_t = BOUNCE_TIME
			attached[0] = false
			attached[1] = false
			air_spin_target = 0.0
		elif _bounce_t > 0.0:
			pass  # отскок ещё разгоняется
		else:
			vel.y = 0.0
			grounded = true
			airborne = false
			air_spin = 0.0
			air_spin_speed = 0.0
			air_spin_target = 0.0
			_launch_t = 0.0
			_bounce_t = 0.0
	else:
		grounded = false

	var sp := Vector2(vel.x, vel.z).length()
	var cap := SPEED * 1.6
	if sp > cap:
		# мягко гасим превышение скорости, а не обрезаем рывком
		var damp := clampf((sp - cap) / sp * 6.0 * dt, 0.0, 1.0)
		vel.x *= 1.0 - damp
		vel.z *= 1.0 - damp
	_collide(dt)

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
	_penalties(dt)
	_pose()


## Наказания за телесную дичь и залипание:
##  • повторение одного и того же действия подряд
##  • рывки скорости (теперь в основном гасятся инерцией)
##  • растянутые/вывернутые руки (изгибы, которые IK вынужден дотягивать)
func _penalties(dt: float) -> void:
	if net == null:
		return
	_pen_t -= dt
	# 1) повторение: одна и та же подпись выхода слишком долго
	var sig := roundf(float(_brain_out[0]) * 4.0) * 100000.0 + roundf(float(_brain_out[1]) * 4.0) * 1000.0 + roundf(float(_brain_out[2]) * 4.0) * 10.0 + roundf(float(_brain_out[3]) * 4.0)
	if absf(sig - _last_sig) < 0.5:
		_sig_same += 1
	else:
		_sig_same = 0
		_last_sig = sig
	if _sig_same > 45 and _pen_t <= 0.0:   # ~0.6 с одно и то же
		net.reinforce(-0.03)
		_sig_same = 0
		_pen_t = 0.25
	# 2) рывок скорости. С инерцией тело само не рвёт больше ~80 м/с², так что
	# порог ловит только внешние пинки (удар уже штрафуется в be_hit отдельно)
	var acc := (vel - _prev_vel).length() / maxf(dt, 0.001)
	if acc > 90.0 and _pen_t <= 0.0:
		net.reinforce(-0.02)
		_pen_t = 0.25
	# 3) растянутые руки = неестественный изгиб
	var body := position + BODY_C + Vector3(0, position.y, 0)
	var worst := 0.0
	for i in 2:
		worst = maxf(worst, hands[i].distance_to(body))
	if worst > 0.9 and _pen_t <= 0.0:
		net.reinforce(-0.025)
		_pen_t = 0.25
	_prev_vel = vel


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
	air_spin_target = randf_range(-8.0, 8.0)
	air_spin_speed = 0.0   # раскрутится с инерцией
	scared_t = 3.0
	attached[0] = false
	attached[1] = false
	if net != null:
		net.reinforce(-0.08)  # наказание: получил по башке


func _collide(dt: float) -> void:
	# столкновения тоже с инерцией: нормальную скорость стена гасит за несколько
	# кадров (WALL_DAMP), а не обнуляет в один кадр
	var k := clampf(WALL_DAMP * dt, 0.0, 1.0)
	var rr := Vector2(position.x, position.z).length()
	if rr > ARENA_HALF:
		var nn := Vector2(position.x, position.z) / rr
		position.x = nn.x * ARENA_HALF
		position.z = nn.y * ARENA_HALF
		var vn0 := vel.x * nn.x + vel.z * nn.y
		if vn0 > 0.0:
			vel.x -= nn.x * vn0 * k
			vel.z -= nn.y * vn0 * k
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
				vel.x -= n.x * vn * k
				vel.z -= n.y * vn * k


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
	_body_acc = Vector3.ZERO
	hand_v[0] = Vector3.ZERO
	hand_v[1] = Vector3.ZERO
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
