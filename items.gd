extends Node3D
## Спавнит предметы на карте: бананы, кубики, мячики.
## Их можно брать (боты — ладонью, игрок — грипом / E), таскать, шлёпать.

const ITEM := preload("res://item.gd")

const SPOTS := [
	[Vector3(1.2, 0.25, 0.6), "banana"],
	[Vector3(-1.0, 0.25, 1.6), "banana"],
	[Vector3(2.5, 0.25, -1.6), "banana"],
	[Vector3(-2.8, 0.25, 0.7), "cube"],
	[Vector3(0.8, 0.25, -2.6), "cube"],
	[Vector3(3.4, 0.25, 1.6), "cube"],
	[Vector3(-0.2, 0.25, -1.0), "ball"],
	[Vector3(1.9, 0.25, 2.4), "ball"],
]

const COLORS := [
	Color(0.95, 0.35, 0.3), Color(0.3, 0.65, 0.95), Color(0.45, 0.85, 0.4),
	Color(0.95, 0.6, 0.25), Color(0.7, 0.45, 0.95),
]


func _ready() -> void:
	for i in SPOTS.size():
		var it = ITEM.new()
		it.kind = SPOTS[i][1]
		it.tint = COLORS[i % COLORS.size()]
		it.position = SPOTS[i][0]
		add_child(it)
