class_name MonkeBot
extends CharacterBody3D
## A little monke bot: walks around on its hands (MonkeAvatar IK), has a mood mode
## (wander / follow / flee / dance / spin / hop), reacts to slaps and can be grabbed, carried
## and thrown like the ragdoll — grip in VR, hold E on PC.
## Physics layer 4: the player's hand casts ignore it (interaction is by distance), so bots
## never block arm movement.

enum Mode { WANDER, FOLLOW, FLEE, DANCE, SPIN, HOP }

const GRAV := 14.0
const EYE_H := 0.606
const BODY_C := Vector3(0, 0.35, 0)

@export var bot_name := "Монки"
@export var fur_color := Color.WHITE
@export var start_mode := -1  # -1 = random

var avatar: MonkeAvatar
var mode: int = Mode.WANDER
var speed := 2.2
var home := Vector3.ZERO
var target := Vector3.ZERO
var yaw := 0.0
var t := 0.0
var phase := 0.0
var tumble := 0.0
var spin := 0.0
var idle := 0.0
var hop_next := 0.0
var slap_t := -99.0

var _held: Array = [false, false]
var _off: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _player: Node3D


func _ready() -> void:
	add_to_group("grabbable")
	add_to_group("bot")
	collision_layer = 4
	collision_mask = 1
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.28
	cap.height = 0.72
	cs.shape = cap
	cs.position = BODY_C
	add_child(cs)

	avatar = load("res://player/monke_avatar.tscn").instantiate()
	avatar.fur_color = fur_color
	add_child(avatar)
	avatar.set_name_tag(bot_name)

	home = global_position
	if start_mode >= 0:
		mode = start_mode
	else:
		mode = randi() % Mode.size()
	speed = randf_range(1.8, 2.8)
	hop_next = randf_range(1.0, 3.0)
	_pick_target()
	_pose_idle()


func _get_player():
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	return _player


func _pick_target() -> void:
	for attempt in 12:
		var p := home + Vector3(randf_range(-8.0, 8.0), 0.0, randf_range(-8.0, 8.0))
		if p.distance_to(global_position) > 2.0:
			target = p
			return
	target = home


func _physics_process(dt: float) -> void:
	t += dt
	if _held[0] or _held[1]:
		_pose_flail(dt)
		return
	if tumble > 0.0:
		tumble -= dt
		spin += dt * 9.0
		if not is_on_floor():
			velocity.y -= GRAV * dt
		move_and_slide()
		_pose_tumble()
		return
	_ai(dt)
	if is_on_floor():
		velocity.y = -0.3
	else:
		velocity.y -= GRAV * dt
	move_and_slide()
	_slap_check()
	_pose_walk(dt)


func _walk_to(p: Vector3, spd: float, dt: float) -> void:
	var d := p - global_position
	d.y = 0.0
	var dist := d.length()
	if dist < 0.7:
		velocity.x = 0.0
		velocity.z = 0.0
		idle -= dt
		if idle <= 0.0:
			_pick_target()
			idle = randf_range(0.4, 2.0)
		return
	var dir := d / dist
	velocity.x = dir.x * spd
	velocity.z = dir.z * spd
	_face(dir.x, dir.z, dt)


func _face(x: float, z: float, dt: float) -> void:
	if absf(x) + absf(z) < 1e-4:
		return
	yaw = lerp_angle(yaw, atan2(-x, -z), clampf(dt * 7.0, 0.0, 1.0))


func _ai(dt: float) -> void:
	var pl = _get_player()
	var to_p := Vector3.ZERO
	var dist := 999.0
	if pl != null:
		to_p = pl.global_position - global_position
		to_p.y = 0.0
		dist = to_p.length()
	if t - slap_t < 5.0:  # scared after a slap: run
		mode = Mode.FLEE

	match mode:
		Mode.WANDER:
			if dist < 1.4 and randf() < dt * 0.8:
				mode = Mode.FLEE
			_walk_to(target, speed, dt)
		Mode.FOLLOW:
			if dist > 2.6:
				_walk_to(pl.global_position, speed * 1.1, dt)
			elif dist < 1.1:
				velocity.x = -to_p.x / maxf(dist, 0.01) * speed
				velocity.z = -to_p.z / maxf(dist, 0.01) * speed
			else:
				velocity.x = 0.0
				velocity.z = 0.0
				_face(to_p.x, to_p.z, dt)
			if dist < 3.0 and is_on_floor() and t > hop_next:
				velocity.y = randf_range(2.5, 4.0)
				hop_next = t + randf_range(1.5, 4.0)
		Mode.FLEE:
			if dist < 4.0 and dist > 0.01:
				velocity.x = -to_p.x / dist * 3.6
				velocity.z = -to_p.z / dist * 3.6
				_face(-to_p.x, -to_p.z, dt)
				if is_on_floor() and randf() < dt * 2.0:
					velocity.y = randf_range(2.0, 3.5)
			else:
				_walk_to(target, speed, dt)
				if t - slap_t > 5.0 and randf() < dt * 0.25:
					mode = Mode.WANDER
		Mode.DANCE:
			velocity.x = 0.0
			velocity.z = 0.0
			if pl != null:
				_face(to_p.x, to_p.z, dt)
			if randf() < dt * 0.15:
				mode = Mode.WANDER
		Mode.SPIN:
			yaw += dt * 5.0
			_walk_to(target, speed * 0.5, dt)
			if randf() < dt * 0.2:
				mode = Mode.WANDER
		Mode.HOP:
			_walk_to(target, speed, dt)
			if is_on_floor() and t > hop_next:
				velocity.y = randf_range(3.5, 5.0)
				hop_next = t + randf_range(0.6, 1.6)
			if randf() < dt * 0.1:
				mode = Mode.WANDER

	# keep bots inside the map
	var r := Vector2(global_position.x - home.x, global_position.z - home.z).length()
	if r > 14.0:
		_pick_target()
		_face(home.x - global_position.x, home.z - global_position.z, dt)


func _slap_check() -> void:
	var pl = _get_player()
	if pl == null:
		return
	for i in 2:
		var hp: Vector3 = pl.loco.hand_pos[i]
		if hp.distance_to(global_position + BODY_C) > 0.55:
			continue
		var hv: Vector3 = pl._hand_vel[i]
		if hv.length() < 1.6:
			continue
		velocity = (hv * 0.9 + Vector3.UP * 1.4).limit_length(9.0)
		tumble = 0.7
		spin = 0.0
		slap_t = t
		mode = Mode.FLEE
		return


## --- posing -----------------------------------------------------------------------------------

func _pose_walk(dt: float) -> void:
	var sp := Vector2(velocity.x, velocity.z).length()
	phase += dt * (0.5 + sp * 0.9)
	var feet := global_position
	var b := Basis(Vector3.UP, yaw)
	var head_y := EYE_H
	if mode == Mode.DANCE:
		head_y += absf(sin(t * 6.0)) * 0.10
	var head := Transform3D(b, feet + Vector3(0, head_y, 0))
	var hands: Array[Transform3D] = []
	for i in 2:
		var x := 0.29 if i == 0 else -0.29
		var local: Vector3
		if mode == Mode.DANCE:
			local = Vector3(x, 0.35 + 0.32 * sin(t * 7.0 + float(i) * PI), 0.25)
		elif sp < 0.3:
			local = Vector3(x, 0.03, 0.36)
		else:
			var p := fposmod(phase + 0.5 * float(i), 1.0)
			local = Vector3(x, 0.03 + sin(p * PI) * 0.18, lerpf(0.42, -0.26, p))
		hands.append(Transform3D(b, feet + b * local))
	avatar.pose(head, hands, [[0.5, 0.2, 0.15], [0.5, 0.2, 0.15]])


func _pose_idle() -> void:
	_pose_walk(0.0)


func _pose_tumble() -> void:
	var feet := global_position
	var b := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, spin)
	var head := Transform3D(b, feet + Vector3(0, EYE_H, 0))
	var hands: Array[Transform3D] = [
		Transform3D(b, feet + b * Vector3(0.3, 0.25, 0.1)),
		Transform3D(b, feet + b * Vector3(-0.3, 0.25, 0.1)),
	]
	avatar.pose(head, hands, [[0.7, 0.4, 0.3], [0.7, 0.4, 0.3]])


func _pose_flail(dt: float) -> void:
	yaw += dt * 2.5
	var feet := global_position
	var b := Basis(Vector3.UP, yaw)
	var head := Transform3D(b, feet + Vector3(0, EYE_H, 0))
	var w := sin(t * 14.0)
	var hands: Array[Transform3D] = [
		Transform3D(b, feet + b * Vector3(0.32, 0.55 + 0.2 * w, 0.2)),
		Transform3D(b, feet + b * Vector3(-0.32, 0.55 - 0.2 * w, 0.2)),
	]
	avatar.pose(head, hands, [[0.8, 0.4, 0.3], [0.8, 0.4, 0.3]])


## --- grabbable API (called by MonkePlayer) ----------------------------------------------------

func try_grab(hand: int, at: Vector3, _aim: Basis) -> bool:
	if _held[hand] or tumble > 0.0:
		return false
	if (global_position + BODY_C).distance_to(at) > 0.75:
		return false
	_held[hand] = true
	_off[hand] = global_position - at
	velocity = Vector3.ZERO
	slap_t = t
	mode = Mode.FLEE
	return true


func drag_grab(hand: int, target: Vector3, dt: float) -> void:
	var goal := target + _off[hand]
	var v := (goal - global_position) / maxf(dt, 0.001)
	global_position = goal
	velocity = v.limit_length(12.0)


func release_grab(hand: int) -> void:
	_held[hand] = false
	if _held[0] or _held[1]:
		return
	var pl = _get_player()
	if pl != null:
		velocity = (pl._hand_vel[hand] * 1.15 + Vector3.UP * 0.8).limit_length(11.0)
	tumble = 0.9
	spin = 0.0
	slap_t = t
	mode = Mode.FLEE
