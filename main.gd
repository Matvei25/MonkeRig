extends Node3D
## Main map script: places the mirror, the changer station and spawns the bots.

const MIRROR := preload("res://mirror.gd")
const CHANGER := preload("res://changer.gd")
const BOTS := preload("res://bots.gd")
const ITEMS := preload("res://items.gd")


func _ready() -> void:
	# mirror front (+Z) looks at the spawn point
	var mirror: Node3D = MIRROR.new()
	mirror.name = "Mirror"
	add_child(mirror)
	mirror.global_position = Vector3(0.0, 1.15, 3.4)  # open ground behind it for the reflected camera
	mirror.look_at(mirror.global_position * 2.0 - Vector3(0, 1.1, 0.5), Vector3.UP)

	# changer board front (-Z) faces the spawn point
	var changer: Node3D = CHANGER.new()
	changer.name = "Changer"
	add_child(changer)
	changer.global_position = Vector3(-1.9, 0.0, -1.2)
	changer.look_at(Vector3(0.0, 0.0, 0.4), Vector3.UP)

	var bots: Node3D = BOTS.new()
	bots.name = "Bots"
	bots.count = 12
	add_child(bots)

	# предметы на полу: бананы, кубики, мячики — их можно брать
	var items: Node3D = ITEMS.new()
	items.name = "Items"
	add_child(items)
