extends Node3D
## Нейро-монка: физический рэгдолл с мозгом.
## Тело — торс + две руки по два звена (RigidBody3D + суставы), всё сталкивается с
## настоящим миром: пол, ящики, стены, другие монки. Никаких «прыжков» и «скоростей»
## в коде нет. Мозг (перцептрон 26 → 32 → 32 → 5) только говорит, КУДА тянуть ладони
## (4 выхода — цель левой/правой ладони: вперёд/вверх относительно торса) и куда
## поворачиваться (5-й). Рука тянется к цели силой (PD-серво → apply_force в ладонь),
## а дальше работает физика: цепь суставов тянет торс, пол и ящики толкают обратно.
## Прижал ладони к полу сильнее себя — отжался и полетел, пока руки не выпрямились.
## Зацепился ладонями впереди — подтянул тело. Всё из положения конечностей.
## Голова крутится сама (смотрит на предмет/бота/игрока), ладонь подхватывает
## предмет (группа item) и держит его, касания тел — входы сети. У бота есть задание
## (принести предмет, подойти к боту/игроку) — за шаги к цели сеть получает награду.

const NET_SCRIPT := preload("res://player/nn_net.gd")
const WEIGHTS := "res://assets/nn/walk_net.json"
const BRAIN_SHAPE := [26, 32, 32, 5]

# --- рэгдолл (размеры как у statue.gd) ---
const TORSO_R := 0.16
const TORSO_H := 0.62
const TORSO_Y := 0.33
const ARM_R := 0.06
const GRAB_RADIUS := 0.34
const MAX_DRAG_SPEED := 14.0

# --- что мозг может попросить у рук ---
const MAX_UP := 0.75          # м — на сколько выше/ниже пола цель ладони
const MAX_FWD := 0.6
const SIDE_X := 0.28
const STEP_PERIOD := 1.0
const ARENA_HALF := 9.0
const SPEED := 4.5
const OUT_SMOOTH := 12.0      # 1/с — выходы сети не дёргаются каждый кадр

# --- силы тела ---
const HAND_FORCE := 26.0      # Н — с какой силой максимум рука тянется к цели
const HAND_KP := 90.0         # Н/м — жёсткость серво руки
const HAND_KD := 14.0         # Н/(м/с) — демпфер (без болтанки)
const TURN_TORQUE := 0.5      # Н·м — поворот торса пятым выходом
const BAL_KP := 4.0           # Н·м/рад — вестибулярка: торс сам выпрямляется
const BAL_KD := 0.55          # Н·м/(рад/с)
const BAL_MAX := 8.0          # Н·м — предел выпрямляющего момента
const HIT_SPEED := 2.2

# --- голова ---
const HEAD_YAW_MAX := deg_to_rad(80.0)     # насколько голова сворачивает от торса
const HEAD_PITCH_MAX := deg_to_rad(50.0)
const HEAD_SMOOTH := 8.0                   # 1/с — голова поворачивается плавно
const HEAD_TARGET_RANGE := 12.0

# --- предметы ---
const PICK_RADIUS := 0.32                  # м — ладонь рядом с предметом = берёт
const CARRY_TIME := 10.0                   # с — сколько держит, потом отпускает
const CARRY_SPEED := 10.0
const CARRY_LEASH := 1.0                   # м — вырвалось дальше = отпускает

# --- задания ---
const TASK_TIME := 25.0                    # с на задание, потом новое
const TASK_ARRIVE := 0.7                   # м — «пришёл к предмету»
const TASK_DELIVER := 0.9                  # м — «донёс до точки»
const TASK_VISIT := 0.9                    # м — «подошёл к боту»
const TASK_VISIT_PLAYER := 1.2
const DROP_ZONES := [
	Vector3(0.0, 0.0, 4.0), Vector3(6.0, 0.0, 2.0), Vector3(-6.0, 0.0, -1.0),
	Vector3(-3.0, 0.0, -8.0), Vector3(3.5, 0.0, -8.0),
]

@export var bot_name := "Нейро-монки"
@export var fur_color := Color(0.55, 0.72, 1.0)
@export var infection_mode := false   # режим заражения (управляет bots.gd)

var infected := false                # этот бот — «вода»
var immune_t := 0.0                  # с — ещё не может заразиться (после старта раунда)
var _winner := false

var net: RefCounted
var avatar: MonkeAvatar
var t := 0.0
var scared_t := 0.0
var _out_s: Array = [0.0, 0.0, 0.0, 0.0, 0.0]
var _brain_out: Array = [0.0, 0.0, 0.0, 0.0, 0.0]

var _bodies: Array[RigidBody3D] = []
var _torso: RigidBody3D
var _upper: Array[RigidBody3D] = []
var _fore: Array[RigidBody3D] = []
var _fore_h: Array[float] = [0.0, 0.0]
var _held: Array = [null, null]  # тело в ладони игрока (per-hand)
var _grab_local: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]

var _hit_cd := 0.0
var _pen_t := 0.0
var _last_sig := -999.0
var _sig_same := 0
var _last_pet := -10.0
var _player = null

var _head_yaw := 0.0
var _head_pitch := 0.0
var _carry: Array = [null, null]          # предмет в ладони (per-hand)
var _carry_t: Array[float] = [0.0, 0.0]
var _touch_item := false
var _touch_bot := false
var _touch_player := false

var task := {}                             # текущее задание
var _task_t := 0.0
var _task_stage := 0
var _task_last_d := -1.0
var _task_label: Label3D


func _ready() -> void:
	add_to_group("grabbable")
	add_to_group("bot")
	var a: MonkeAvatar = load("res://player/monke_avatar.tscn").instantiate()
	a.fur_color = fur_color
	add_child(a)
	avatar = a
	avatar.set_name_tag(bot_name)
	net = NET_SCRIPT.load_expanded(WEIGHTS, BRAIN_SHAPE)
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var wild := rng.randf_range(0.08, 0.45)
	net.mutate(rng, wild, rng.randf_range(0.2, 0.7))
	if rng.randf() < 0.25:
		net.mutate(rng, 0.9, 1.2)  # изредка совсем слетевший мозг
	t = rng.randf_range(0.0, 5.0)
	_build()
	_pose()


# ============================ рэгдолл ============================

func _rest_off(sk: Skeleton3D, s: float, bone: String) -> Vector3:
	return sk.get_bone_global_rest(sk.find_bone(bone)).origin * s


func _make_body(shape: Shape3D, mass: float, pos: Vector3, bas: Basis, mat: PhysicsMaterial) -> RigidBody3D:
	var b := RigidBody3D.new()
	b.collision_layer = 1
	b.collision_mask = 1
	b.add_to_group("loose_body")
	b.mass = mass
	b.physics_material_override = mat
	b.linear_damp = 0.15
	b.angular_damp = 1.2
	b.can_sleep = true
	b.contact_monitor = true
	b.max_contacts_reported = 4
	var cs := CollisionShape3D.new()
	cs.shape = shape
	b.add_child(cs)
	add_child(b)
	b.global_transform = Transform3D(bas, pos)
	_bodies.append(b)
	return b


func _joint(a: RigidBody3D, b: RigidBody3D, pos: Vector3, swing_deg: float, twist_deg: float) -> void:
	var j := ConeTwistJoint3D.new()
	j.swing_span = deg_to_rad(swing_deg)
	j.twist_span = deg_to_rad(twist_deg)
	j.softness = 0.9
	j.relaxation = 1.0
	add_child(j)
	j.global_position = pos
	j.node_a = j.get_path_to(a)
	j.node_b = j.get_path_to(b)


func _ground_below(at: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.5, at + Vector3.DOWN * 3.0)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit["position"].y if not hit.is_empty() else 0.0


## Поза гориллы: торс сидит на полу, руки согнуты, ладони стоят на полу впереди.
func _build() -> void:
	var sk := avatar.skeleton
	var s: float = absf(avatar.model.scale.x)
	var b := Basis(Vector3.UP, randf_range(-PI, PI))
	var origin := global_position
	var g := _ground_below(Vector3(origin.x, 0.4, origin.z))

	var hand_mat := PhysicsMaterial.new()
	hand_mat.friction = 1.0
	hand_mat.bounce = 0.0
	var body_mat := PhysicsMaterial.new()
	body_mat.friction = 0.9
	body_mat.bounce = 0.05

	var torso_pos := Vector3(origin.x, g + TORSO_Y + 0.05, origin.z)
	var cap := CapsuleShape3D.new()
	cap.radius = TORSO_R
	cap.height = TORSO_H
	_torso = _make_body(cap, 1.3, torso_pos, b, body_mat)

	for i in 2:
		var side := "L" if i == 0 else "R"
		var sx := -1.0 if i == 0 else 1.0
		var up := _rest_off(sk, s, "UpperArm." + side)
		var lo := _rest_off(sk, s, "LowerArm." + side)
		var ha := _rest_off(sk, s, "Hand." + side)
		var upper_len := up.distance_to(lo)
		var fh := lo.distance_to(ha) + 0.16

		var shoulder := torso_pos + b * Vector3(sx * 0.19, 0.20, 0.0)
		var elbow_dir := (b * Vector3(sx * 0.08, -1.0, 0.05)).normalized()
		var elbow := shoulder + elbow_dir * upper_len
		var hand_dir := (b * Vector3(0.0, -0.28, 1.0)).normalized()
		var tip := elbow + hand_dir * fh
		if tip.y < g + 0.04:
			# доворачиваем ладонь так, чтобы костяшки встали на пол
			var dy := elbow.y - (g + 0.04)
			var fw := sqrt(maxf(fh * fh - dy * dy, 1e-4))
			hand_dir = (b * Vector3(0.0, -dy, fw)).normalized()
			tip = elbow + hand_dir * fh

		var uc := CapsuleShape3D.new()
		uc.radius = ARM_R
		uc.height = maxf(upper_len + ARM_R * 2.0, ARM_R * 2.02)
		var up_body := _make_body(uc, 0.30, shoulder + elbow_dir * upper_len * 0.5, Basis(Quaternion(Vector3.UP, elbow_dir)), body_mat)

		var fc := CapsuleShape3D.new()
		fc.radius = ARM_R + 0.015
		fc.height = maxf(fh, (ARM_R + 0.015) * 2.02)
		var fore_body := _make_body(fc, 0.25, elbow + hand_dir * fh * 0.5, Basis(Quaternion(Vector3.DOWN, hand_dir)), hand_mat)
		_fore_h[i] = fh

		up_body.add_collision_exception_with(_torso)
		fore_body.add_collision_exception_with(up_body)
		fore_body.add_collision_exception_with(_torso)
		_joint(_torso, up_body, shoulder, 55.0, 40.0)
		_joint(up_body, fore_body, elbow, 80.0, 30.0)
		_upper.append(up_body)
		_fore.append(fore_body)


## Ладонь — конец предплечья (капсула смотрит -Y в кисть).
func _palm(i: int) -> Vector3:
	var gt := _fore[i].global_transform
	return gt.origin + (gt.basis * Vector3.DOWN).normalized() * (_fore_h[i] * 0.5)


func get_center() -> Vector3:
	return _torso.global_position


# ============================ мозг и силы ============================

func _get_player():
	if not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	return _player


func _nearest_bot(max_d := 12.0) -> Node3D:
	var best: Node3D = null
	var best_d := max_d
	for b in get_tree().get_nodes_in_group("bot"):
		if b == self or not is_instance_valid(b):
			continue
		var d: float = b.get_center().distance_to(_torso.global_position)
		if d < best_d:
			best_d = d
			best = b
	return best


func _nearest_item(max_d := 12.0) -> RigidBody3D:
	var best: RigidBody3D = null
	var best_d := max_d
	var c := _torso.global_position
	for it in get_tree().get_nodes_in_group("item"):
		if not is_instance_valid(it) or it.is_taken():
			continue
		var d: float = it.global_position.distance_to(c)
		if d < best_d:
			best_d = d
			best = it
	return best


## Что бот чувствует кожей: касания предметов, других ботов и игрока.
func _touch_update() -> void:
	_touch_item = false
	_touch_bot = false
	_touch_player = false
	for b in _bodies:
		if not is_instance_valid(b):
			continue
		for o in b.get_colliding_bodies():
			if o == null or not is_instance_valid(o):
				continue
			if o.is_in_group("item"):
				_touch_item = true
			elif o.is_in_group("bot"):
				_touch_bot = true
			elif o.is_in_group("player"):
				_touch_player = true


## Ладонь наткнулась на предмет — берём в руку.
func _pickup_check() -> void:
	for i in 2:
		if _carry[i] != null or _held[i] != null:
			continue
		var tip := _palm(i)
		var best: RigidBody3D = null
		var best_d := PICK_RADIUS
		for it in get_tree().get_nodes_in_group("item"):
			if not is_instance_valid(it) or it.is_taken():
				continue
			var d: float = it.global_position.distance_to(tip)
			if d < best_d:
				best_d = d
				best = it
		if best != null:
			_take_item(i, best)


func _take_item(i: int, it: RigidBody3D) -> void:
	_carry[i] = it
	_carry_t[i] = CARRY_TIME
	it.hold_by(self)
	for b in _bodies:
		if is_instance_valid(b):
			it.add_collision_exception_with(b)  # своё тело предмет не толкает
	it.sleeping = false


func _drop_item(i: int) -> void:
	var it = _carry[i]
	_carry[i] = null
	if it != null and is_instance_valid(it):
		it.release_from(self)
		for b in _bodies:
			if is_instance_valid(b):
				it.remove_collision_exception_with(b)


## Предмет в ладони едет за ладонью; через CARRY_TIME (или если вырвался) — отпускает.
func _hold_update(dt: float) -> void:
	for i in 2:
		var it = _carry[i]
		if it == null:
			continue
		if not is_instance_valid(it) or it.holder != self:
			_carry[i] = null
			continue
		_carry_t[i] -= dt
		var goal := _palm(i)
		var v: Vector3 = (goal - it.global_position) * 14.0
		it.linear_velocity = v.limit_length(CARRY_SPEED)
		it.angular_velocity *= 0.8
		it.sleeping = false
		if _carry_t[i] <= 0.0 or it.global_position.distance_to(goal) > CARRY_LEASH:
			_drop_item(i)


# ============================ задания ============================

## Кто чем занят: «взять банан и принести», «подойти к боту», «подойти к игроку».
## Награда — за каждый шаг к цели (shaping), за этапы и за выполнение.
func _new_task() -> void:
	var k := "roam"
	var r := randf()
	if r < 0.5:
		k = "fetch"
	elif r < 0.75:
		k = "visit"
	elif _get_player() != null:
		k = "visit_player"
	task = {"kind": k}
	_task_stage = 0
	_task_t = TASK_TIME
	_task_last_d = -1.0
	if k == "fetch":
		var it := _nearest_item(60.0)
		if it != null:
			task["item"] = it
			task["dest"] = DROP_ZONES[randi() % DROP_ZONES.size()]
		else:
			task = {"kind": "visit"}
			k = "visit"
	if k == "visit":
		var foe = _nearest_bot(60.0)
		if foe != null:
			task["target"] = foe
		else:
			task = {"kind": "roam"}
	_task_label_update()


func _carrying(it) -> bool:
	return it != null and (_carry[0] == it or _carry[1] == it)


func _task_point() -> Vector3:
	match String(task.get("kind", "")):
		"fetch":
			if _task_stage >= 2:
				return task["dest"]
			var it = task.get("item")
			if it != null and is_instance_valid(it):
				return it.global_position
			return task["dest"]
		"visit":
			var t = task.get("target")
			if t != null and is_instance_valid(t):
				return t.get_center()
		"visit_player":
			var pl = _get_player()
			if pl != null:
				return pl.global_position
	return _torso.global_position


func _task_label_update() -> void:
	if _task_label == null or not is_instance_valid(_task_label):
		var l := Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.font_size = 28
		l.pixel_size = 0.0011
		l.outline_size = 8
		l.outline_modulate = Color(0, 0, 0, 0.85)
		add_child(l)
		_task_label = l
	if infection_mode:
		_task_label.text = "ПОБЕДИТЕЛЬ!" if _winner else ("ВОДА 💧" if infected else "жив")
		return
	var text := "задание: гулять"
	match String(task.get("kind", "")):
		"fetch":
			var it = task.get("item")
			var what := "предмет"
			if it != null and is_instance_valid(it) and it.has_method("title"):
				what = it.title()
			text = ("задание: несу %s" if _task_stage >= 2 else "задание: взять %s") % what
		"visit":
			var t = task.get("target")
			text = "задание: к боту %s" % (t.bot_name if t != null and is_instance_valid(t) else "?")
		"visit_player":
			text = "задание: к игроку"
	_task_label.text = text


# ============================ заражение ============================

## Вода/живой: перекрасить мех в лаву и обновить метку.
func set_infected(on: bool) -> void:
	_winner = false
	_task_last_d = -1.0
	if on != infected:
		infected = on
		if avatar != null:
			avatar.set_infected(on)
	_task_label_update()


func set_immune(t: float) -> void:
	immune_t = t


func show_winner() -> void:
	_winner = true
	_task_label_update()


func _nearest_bot_flag(want_infected: bool, max_d := 30.0) -> Node3D:
	var best: Node3D = null
	var best_d := max_d
	for b in get_tree().get_nodes_in_group("bot"):
		if b == self or not is_instance_valid(b):
			continue
		if b.infected != want_infected:
			continue
		var d: float = b.get_center().distance_to(_torso.global_position)
		if d < best_d:
			best_d = d
			best = b
	return best


## Вода тянется к живым (награда за приближение), живые убегают от воды.
func _infection_policy(_dt: float) -> void:
	var tgt: Node3D = _nearest_bot_flag(not infected)
	if tgt == null:
		_task_last_d = -1.0
		return
	var d: float = tgt.get_center().distance_to(_torso.global_position)
	if _task_last_d >= 0.0:
		var dd := d - _task_last_d
		if infected:
			if dd < -0.002:
				net.reinforce(minf(0.01, -dd * 0.1))
		else:
			if dd > 0.002:
				net.reinforce(minf(0.01, dd * 0.1))     # уходит от воды — хорошо
			elif dd < -0.002:
				net.reinforce(-minf(0.005, -dd * 0.05))  # подпустил воду — плохо
	_task_last_d = d


func _task_update(dt: float) -> void:
	if infection_mode:
		_infection_policy(dt)
		return
	if task.is_empty():
		_new_task()
		return
	_task_t -= dt
	var kind := String(task.get("kind", ""))
	if kind == "fetch" and _task_stage < 2:
		var it0 = task.get("item")
		if it0 == null or not is_instance_valid(it0) or (it0.is_taken() and not _carrying(it0)):
			_new_task()
			return
	elif kind == "visit":
		var t0 = task.get("target")
		if t0 == null or not is_instance_valid(t0):
			_new_task()
			return
	elif kind == "visit_player" and _get_player() == null:
		_new_task()
		return

	var d: float = _task_point().distance_to(_torso.global_position)
	if _task_last_d >= 0.0:
		var dd := d - _task_last_d
		if dd < -0.002:
			net.reinforce(minf(0.003, -dd * 0.02))   # стало ближе — молодца
		elif dd > 0.002:
			net.reinforce(-minf(0.001, dd * 0.008))
	_task_last_d = d

	match kind:
		"fetch":
			var it = task["item"]
			if _task_stage == 0:
				if d < TASK_ARRIVE:
					_task_stage = 1
					net.reinforce(0.06)
					_task_last_d = -1.0
					_task_label_update()
			elif _task_stage == 1:
				if _carrying(it):
					_task_stage = 2
					net.reinforce(0.1)
					_task_last_d = -1.0
					_task_label_update()
			elif _task_stage == 2:
				if not _carrying(it):
					_new_task()
					return
				if d < TASK_DELIVER:
					net.reinforce(0.25)
					_new_task()
					return
		"visit":
			if d < TASK_VISIT:
				net.reinforce(0.15)
				_new_task()
				return
		"visit_player":
			if d < TASK_VISIT_PLAYER:
				net.reinforce(0.15)
				scared_t = 0.0
				_new_task()
				return
	if _task_t <= 0.0:
		_new_task()


## Кого боятся/догоняют: в заражении — противоположную сторону (вода << живых,
## живые << воду), иначе просто ближайшего бота.
func _sense_foe() -> Node3D:
	if infection_mode:
		var t: Node3D = _nearest_bot_flag(not infected)
		if t != null:
			return t
	return _nearest_bot()


## Куда смотрит голова: предмет в руке, ближайший предмет, бот или игрок.
func _look_update(dt: float) -> void:
	var target := Vector3.INF
	for i in 2:
		var it = _carry[i]
		if it != null and is_instance_valid(it):
			target = it.global_position
			break
	if target == Vector3.INF:
		var it := _nearest_item(HEAD_TARGET_RANGE)
		if it != null:
			target = it.global_position
	if target == Vector3.INF:
		var foe = _nearest_bot(8.0)
		if foe != null:
			target = foe.get_center()
	if target == Vector3.INF:
		var pl = _get_player()
		if pl != null and pl.global_position.distance_to(_torso.global_position) < 10.0:
			target = pl.global_position
	var axes := _fwd_axes()
	var f: Vector3 = axes[0]
	var r: Vector3 = axes[1]
	var yaw_d := 0.0
	var pitch_d := 0.0
	if target != Vector3.INF:
		var dir := (target - _torso.global_position).normalized()
		yaw_d = clampf(atan2(r.dot(dir), f.dot(dir)), -HEAD_YAW_MAX, HEAD_YAW_MAX)
		pitch_d = clampf(asin(clampf(dir.y, -1.0, 1.0)), -HEAD_PITCH_MAX, HEAD_PITCH_MAX)
	var k := 1.0 - exp(-HEAD_SMOOTH * dt)
	_head_yaw = lerp_angle(_head_yaw, yaw_d, k)
	_head_pitch = lerpf(_head_pitch, pitch_d, k)


func _fwd_axes() -> Array:
	var f: Vector3 = _torso.global_transform.basis.z
	f.y = 0.0
	if f.length_squared() < 1e-6:
		f = Vector3.FORWARD
	f = f.normalized()
	return [f, Vector3.UP.cross(f)]


## 26 входов относительно торса: где ближайший собрат и игрок, своя скорость,
## где ладони (вперёд/высота), касаются ли они чего-нибудь, позиция на карте, часы,
## где ближайший предмет, держит ли что-то, касается ли предмета/бота.
func sense(foe, pl) -> Array:
	var axes := _fwd_axes()
	var f: Vector3 = axes[0]
	var r: Vector3 = axes[1]
	var c := _torso.global_position
	var db := Vector3.ZERO
	var dbd := 20.0
	if foe != null:
		db = foe.get_center() - c
		db.y = 0.0
		dbd = db.length()
		if dbd > 0.001:
			db /= dbd
	var dp := Vector3.ZERO
	var dpd := 20.0
	if pl != null:
		dp = pl.global_position - c
		dp.y = 0.0
		dpd = dp.length()
		if dpd > 0.001:
			dp /= dpd
	var bx := r.dot(db)
	var bz := f.dot(db)
	var px := r.dot(dp)
	var pz := f.dot(dp)
	var ang_b := atan2(bz, bx)
	var ang_p := atan2(pz, px)
	var v: Vector3 = _torso.linear_velocity
	var l: Vector3 = _palm(0) - c
	var rr: Vector3 = _palm(1) - c
	var floor_ref := c.y - TORSO_Y
	var it := _nearest_item(20.0)
	var ix := 0.0
	var iz := 0.0
	var idist := 1.0
	if it != null:
		var di: Vector3 = it.global_position - c
		idist = clampf(di.length() / 20.0, 0.0, 1.0)
		di.y = 0.0
		if di.length_squared() > 0.001:
			di = di.normalized()
			ix = r.dot(di)
			iz = f.dot(di)
	return [
		bx, bz, clampf(dbd, 0.0, 20.0) / 20.0,
		px, pz, clampf(dpd, 0.0, 20.0) / 20.0,
		cos(2.0 * ang_b), sin(2.0 * ang_b),
		cos(2.0 * ang_p), sin(2.0 * ang_p),
		r.dot(v) / SPEED, f.dot(v) / SPEED,
		f.dot(l), _palm(0).y - floor_ref, 1.0 if _fore[0].get_contact_count() > 0 else 0.0,
		f.dot(rr), _palm(1).y - floor_ref, 1.0 if _fore[1].get_contact_count() > 0 else 0.0,
		c.x / ARENA_HALF, c.z / ARENA_HALF,
		sin(TAU * t / STEP_PERIOD),
		ix, iz, idist, 1.0 if (_carry[0] != null or _carry[1] != null) else 0.0,
		1.0 if _touch_item else 0.0, 1.0 if _touch_bot else 0.0,
	]


func _physics_process(dt: float) -> void:
	if dt <= 0.0:
		return
	t += dt
	_hit_cd -= dt
	if scared_t > 0.0:
		scared_t -= dt
	if immune_t > 0.0:
		immune_t -= dt

	if _held[0] != null or _held[1] != null:
		_pose()
		return

	_brain_out = net.forward(sense(_sense_foe(), _get_player()))
	var k_s := 1.0 - exp(-OUT_SMOOTH * dt)
	for k in 5:
		_out_s[k] = lerpf(float(_out_s[k]), float(_brain_out[k]), k_s)

	_drive(dt)
	_touch_update()
	_pickup_check()
	_hold_update(dt)
	_task_update(dt)
	_look_update(dt)
	_punch_check()
	_pet_check()
	_penalties(dt)
	_pose()


## Мозг просит — тело отвечает силами: серво каждой ладони, вестибулярка и поворот торса.
func _drive(dt: float) -> void:
	var axes := _fwd_axes()
	var f: Vector3 = axes[0]
	var r: Vector3 = axes[1]
	var c := _torso.global_position
	for i in 2:
		var side := SIDE_X if i == 0 else -SIDE_X
		# цель ладони в мире: вбок/вперёд/вверх относительно торса; up отсчитывается
		# от «пола под торсом», поэтому отрицательный выход = давим в пол
		var goal: Vector3 = c + r * side + f * (float(_out_s[i * 2]) * MAX_FWD) \
			+ Vector3.UP * (float(_out_s[i * 2 + 1]) * MAX_UP - TORSO_Y)
		_servo(i, goal)

	# вестибулярка: торс сам подтягивается в вертикаль (момент ограничен)
	var up: Vector3 = _torso.global_transform.basis.y.normalized()
	var corr: Vector3 = up.cross(Vector3.UP)
	var w: Vector3 = _torso.angular_velocity
	var torque: Vector3 = corr * BAL_KP - Vector3(w.x, 0.0, w.z) * BAL_KD
	torque = torque.limit_length(BAL_MAX)
	_torso.apply_torque(torque)
	# пятый выход — поворот вправо-влево
	_torso.apply_torque(Vector3.UP * (float(_out_s[4]) * TURN_TORQUE))


## Рука — это серво: сила пропорциональна промаху и гасится скоростью ладони.
## Сила прикладывается В ЛАДОНЬ, поэтому момент закручивает предплечье, elbow-сустав
## тянет плечо, плечевой — торс, а столкновения решает движок.
func _servo(i: int, goal: Vector3) -> void:
	var fore: RigidBody3D = _fore[i]
	var tip := _palm(i)
	var off := tip - fore.global_position
	var v: Vector3 = fore.linear_velocity + fore.angular_velocity.cross(off)
	var force: Vector3 = (goal - tip) * HAND_KP - v * HAND_KD
	if force.length() > HAND_FORCE:
		force = force.normalized() * HAND_FORCE
	fore.apply_force(force, off)


func _punch_check() -> void:
	if _hit_cd > 0.0:
		return
	for i in 2:
		var fore: RigidBody3D = _fore[i]
		var tip := _palm(i)
		var v: Vector3 = fore.linear_velocity + fore.angular_velocity.cross(tip - fore.global_position)
		if v.length() < HIT_SPEED:
			continue
		for b in get_tree().get_nodes_in_group("bot"):
			if b == self or not is_instance_valid(b):
				continue
			if tip.distance_to(b.get_center()) < 0.6:
				net.reinforce(0.05)   # награда: удар попал
				_hit_cd = 0.45
				return


func _pet_check() -> void:
	var pl = _get_player()
	if pl == null:
		return
	for i in 2:
		var hp: Vector3 = pl.loco.hand_pos[i]
		if hp.distance_to(_torso.global_position) > 0.62:
			continue
		if pl._hand_vel[i].length() < 1.6 and t - _last_pet > 0.6:
			_last_pet = t
			net.reinforce(0.06)
			scared_t = 0.0


## Наказания за телесную дичь: долбить одно и то же действие, лежать плашмя.
func _penalties(dt: float) -> void:
	if net == null:
		return
	_pen_t -= dt
	var sig := roundf(float(_brain_out[0]) * 4.0) * 100000.0 + roundf(float(_brain_out[1]) * 4.0) * 1000.0 + roundf(float(_brain_out[2]) * 4.0) * 10.0 + roundf(float(_brain_out[3]) * 4.0)
	if absf(sig - _last_sig) < 0.5:
		_sig_same += 1
	else:
		_sig_same = 0
		_last_sig = sig
	if _sig_same > 45 and _pen_t <= 0.0:
		net.reinforce(-0.03)
		_sig_same = 0
		_pen_t = 0.25
	var up_y: float = _torso.global_transform.basis.y.y
	if up_y < 0.35 and _pen_t <= 0.0:
		net.reinforce(-0.02)   # валяется на боку
		_pen_t = 0.5


## Удар напрямую (в обычной драке импульсы передаёт сам движок через столкновения).
func be_hit(impulse: Vector3, _from) -> void:
	if _held[0] != null or _held[1] != null:
		return
	_torso.apply_central_impulse(impulse.limit_length(11.0) * _torso.mass)
	scared_t = 3.0
	if net != null:
		net.reinforce(-0.08)
	for i in 2:
		if _carry[i] != null:
			_drop_item(i)


# ============================ аватар ============================

func _pose() -> void:
	var s: float = absf(avatar.model.scale.x)
	var tp := _torso.global_position
	var axes := _fwd_axes()
	var f0: Vector3 = axes[0]
	var r0: Vector3 = axes[1]
	var eye := tp + Vector3(0, avatar.EYE.y * s - TORSO_Y, 0)
	# голова крутится сама: смотрит на цель (предмет/бота/игрока), а не просто вперёд торса
	var cp := cos(_head_pitch)
	var hdir := (f0 * cos(_head_yaw) * cp + r0 * sin(_head_yaw) * cp + Vector3.UP * sin(_head_pitch)).normalized()
	var head := Transform3D(Basis.looking_at(hdir, Vector3.UP), eye)
	var hands: Array[Transform3D] = []
	for i in 2:
		var f := _fore[i]
		var tf := f.global_transform
		var finger_dir := (tf.basis * Vector3.DOWN).normalized()
		var z := -finger_dir
		var x := Vector3.UP.cross(z)
		if x.length_squared() < 1e-4:
			x = Vector3.RIGHT
		x = x.normalized()
		var y := z.cross(x)
		var palm := tf.origin + finger_dir * (_fore_h[i] * 0.5)
		hands.append(Transform3D(Basis(x, y, z), palm))
	avatar.pose(head, hands, [[0.35, 0.15, 0.2], [0.35, 0.15, 0.2]])
	if _task_label != null and is_instance_valid(_task_label):
		_task_label.global_position = eye + Vector3.UP * 0.30


# ============================ игрок берёт в руки ============================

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
	best.collision_layer = 2  # вне маски хватов игрока, чтобы не толкать его риг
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
		if not (body in _held):
			body.collision_layer = 1
		body.gravity_scale = 1.0
		body.linear_velocity = body.linear_velocity.limit_length(12.0)
