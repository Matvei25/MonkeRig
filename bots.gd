extends Node3D
## Spawns a swarm of NN monke bots (player/nn_monke.gd) around the map:
## random fur colours, names and moods.
## infection = true: режим заражения — один бот «вода» (lava-мех), касается живых и
## заражает их; последний выживший побеждает и получает награду. Задания при этом выкл.

@export var count := 12
@export var infection := true

const COLORS := [
	Color(1, 1, 1), Color(0.95, 0.30, 0.25), Color(1, 0.55, 0.15), Color(1, 0.88, 0.30),
	Color(0.35, 0.82, 0.30), Color(0.30, 0.85, 0.90), Color(0.30, 0.50, 1.0), Color(0.65, 0.35, 0.95),
	Color(1.0, 0.50, 0.78), Color(0.16, 0.16, 0.18),
]
const NAMES := [
	"Балбес", "Кенор", "Буба", "Чикибам", "Услада", "Монки-Вонки",
	"Абдулла", "Хасбик", "Степан", "Тузик", "Карась", "Пельмень",
]
const OBSTACLES := [
	[Vector2(-2.2, -3.0), 0.9], [Vector2(-3.3, -3.6), 0.9], [Vector2(-4.4, -4.6), 1.7],
	[Vector2(3.0, -5.0), 0.7], [Vector2(5.4, -5.0), 0.7], [Vector2(-5.0, 2.0), 1.2],
	[Vector2(0.0, -11.0), 3.5], [Vector2(0.0, 3.4), 1.4], [Vector2(-1.9, -1.2), 1.2],
]

# --- режим заражения ---
const INFECT_DIST := 0.85      # м между торсами — вода касается и заражает
const ROUND_PAUSE := 5.0       # с между раундами
const ROUND_IMMUNE := 1.5      # с — после старта раунда заразиться нельзя
const INFECT_REWARD := 0.2     # награда воде за заражение
const ROUND_MAX := 45.0        # с — если за это время не всех заразили, раунд просто кончается
const WIN_REWARD := 0.5        # награда последнему выжившему

var _rng := RandomNumberGenerator.new()
var _bots: Array = []
var _round_active := false
var _pause := 1.0
var _round_t := 0.0
var _infect_count := {}   # бот → сколько заразил за раунд


func _ready() -> void:
	_rng.seed = 20270101
	var scr: Script = load("res://player/nn_monke.gd")
	for i in count:
		var b = scr.new()
		b.bot_name = NAMES[i % NAMES.size()]
		b.fur_color = COLORS[(i * 3 + 1) % COLORS.size()]
		b.position = _spot()
		b.infection_mode = infection
		add_child(b)
		_bots.append(b)


func _spot() -> Vector3:
	for attempt in 40:
		var ang := _rng.randf_range(0.0, TAU)
		var r := _rng.randf_range(2.5, 11.0)
		var p := Vector3(cos(ang) * r, 0.1, sin(ang) * r - 1.0)
		var ok := true
		for o in OBSTACLES:
			if Vector2(p.x - o[0].x, p.z - o[0].y).length() < o[1] + 0.5:
				ok = false
				break
		if ok:
			return p
	return Vector3(_rng.randf_range(-8, 8), 0.1, _rng.randf_range(-8, 4))


func _process(dt: float) -> void:
	if not infection:
		return
	if not _round_active:
		_pause -= dt
		if _pause <= 0.0:
			_start_round()
		return
	_round_t += dt
	var alive: Array = []
	for b in _bots:
		if is_instance_valid(b) and not b.infected:
			alive.append(b)
	if alive.size() <= 1 or _round_t > ROUND_MAX:
		_finish_round(alive)
		return
	for inf in _bots:
		if not is_instance_valid(inf) or not inf.infected:
			continue
		for v in alive:
			if not is_instance_valid(v) or v.infected or v.immune_t > 0.0:
				continue
			if inf.get_center().distance_to(v.get_center()) < INFECT_DIST:
				v.set_infected(true)
				_infect_count[inf] = int(_infect_count.get(inf, 0)) + 1
				if inf.net != null:
					inf.net.reinforce(INFECT_REWARD)


func _start_round() -> void:
	_round_active = true
	_round_t = 0.0
	_infect_count.clear()
	if _bots.is_empty():
		return
	var pick = _bots[_rng.randi() % _bots.size()]
	for b in _bots:
		if not is_instance_valid(b):
			continue
		b.set_immune(ROUND_IMMUNE if b != pick else 0.0)
		b.set_infected(b == pick)


func _finish_round(alive: Array) -> void:
	_round_active = false
	_pause = ROUND_PAUSE
	var winner = null
	if alive.size() == 1 and is_instance_valid(alive[0]):
		winner = alive[0]
		if winner.net != null:
			winner.net.reinforce(WIN_REWARD)
		winner.show_winner()
	_evolve(winner)


## Отбор: победитель (последний живой) и самая злая вода становятся элитой и
## передают мозг остальным — скрещивание + мутация. Следующее поколение играет лучше.
func _evolve(winner) -> void:
	var elite: Array = []
	if winner != null:
		elite.append(winner)
	var top_water = null
	var top_k := 0
	for b in _bots:
		var k: int = int(_infect_count.get(b, 0))
		if is_instance_valid(b) and k > top_k:
			top_k = k
			top_water = b
	if top_water != null and not (top_water in elite):
		elite.append(top_water)
	if elite.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for b in _bots:
		if not is_instance_valid(b) or b in elite:
			continue
		var parent = elite[rng.randi() % elite.size()]
		if parent.net == null or b.net == null:
			continue
		var child = parent.net.recombine(b.net, rng)
		child.mutate(rng, 0.15, 0.3)
		b.net = child
