extends Node3D
## Spawns a swarm of NN monke bots (player/nn_monke.gd) around the map:
## random fur colours, names and moods.

@export var count := 12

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

# >0.5 — драчливый, <0.5 — мирный
const AGGRESSION := [0.75, 0.30, 0.85, 0.45, 0.90, 0.20, 0.65, 0.50, 0.80, 0.35, 0.70, 0.55]

var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 20270101
	var scr: Script = load("res://player/nn_monke.gd")
	for i in count:
		var b = scr.new()
		b.bot_name = NAMES[i % NAMES.size()]
		b.fur_color = COLORS[(i * 3 + 1) % COLORS.size()]
		b.aggression = AGGRESSION[i % AGGRESSION.size()]
		b.position = _spot()
		add_child(b)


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
