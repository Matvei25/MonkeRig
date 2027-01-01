extends Node3D
## The changer station: a board with fur colour swatches and a name picker.
## Touch a swatch or an arrow with a hand (or walk the head into it) — no clicking needed.
## Local -Z is the front (so look_at() aims it at the player).

const SWATCHES := [
	Color(1, 1, 1), Color(0.95, 0.30, 0.25), Color(1, 0.55, 0.15), Color(1, 0.88, 0.30),
	Color(0.35, 0.82, 0.30), Color(0.30, 0.85, 0.90), Color(0.30, 0.50, 1.0), Color(0.65, 0.35, 0.95),
	Color(1.0, 0.50, 0.78), Color(0.16, 0.16, 0.18),
]
const NAMES := [
	"Матвей", "Юсикс", "Царь всея Ирака", "Мужик с пальцем", "Балбес", "Кенор",
	"Абу-Даби", "Монки-Вонки", "Абдулла", "Хасбик", "Дядя Стёпа", "Шрек",
]
const TOUCH_R := 0.16
const BOARD_W := 1.7
const BOARD_H := 1.15
const BOARD_Y := 1.35

var _swatches: Array = []  # [node, color]
var _arrows: Array = []  # [node, delta]
var _armed: Array = []  # per trigger
var _name_label: Label3D
var _name_idx := 0


func _ready() -> void:
	_build()


func _label(text: String, size: int, pos: Vector3) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.pixel_size = 0.003
	l.outline_size = 10
	l.outline_modulate = Color(0, 0, 0, 0.9)
	l.position = pos
	l.rotation = Vector3(0, PI, 0)  # board front is -Z
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	add_child(l)
	return l


func _build() -> void:
	var board_mat := StandardMaterial3D.new()
	board_mat.albedo_color = Color(0.20, 0.22, 0.27)
	board_mat.roughness = 1.0

	var board := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(BOARD_W, BOARD_H, 0.08)
	bm.material = board_mat
	board.mesh = bm
	board.position = Vector3(0, BOARD_Y, 0.05)
	add_child(board)

	var post := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.14, BOARD_Y, 0.14)
	pm.material = board_mat
	post.mesh = pm
	post.position = Vector3(0, BOARD_Y * 0.5, 0.08)
	add_child(post)

	_label("ЦВЕТ", 42, Vector3(0, BOARD_Y + 0.42, -0.02))

	# colour swatches in a row
	var n := SWATCHES.size()
	for i in n:
		var c: Color = SWATCHES[i]
		var m := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.06
		sm.height = 0.12
		sm.radial_segments = 16
		sm.rings = 8
		var mat := StandardMaterial3D.new()
		mat.albedo_color = c
		mat.roughness = 0.9
		sm.material = mat
		m.mesh = sm
		var x := lerpf(-0.66, 0.66, float(i) / float(n - 1))
		m.position = Vector3(x, BOARD_Y + 0.22, -0.02)
		add_child(m)
		_swatches.append([m, c])
		_armed.append(true)

	_label("ИМЯ", 42, Vector3(0, BOARD_Y - 0.05, -0.02))

	_name_label = _label(NAMES[0], 64, Vector3(0, BOARD_Y - 0.30, -0.04))
	_name_label.outline_size = 16

	for d in [-1, 1]:
		var a := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(0.14, 0.14, 0.06)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.80, 0.25)
		am.material = mat
		a.mesh = am
		a.position = Vector3(0.62 * d, BOARD_Y - 0.30, -0.03)
		add_child(a)
		_arrows.append([a, d])
		_armed.append(true)


func _physics_process(_dt: float) -> void:
	var player = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var points: Array[Vector3] = [player.head_transform().origin]
	for i in 2:
		points.append(player.loco.hand_pos[i])
	var hit := _nearest(points, _swatches)
	for i in _swatches.size():
		if i == hit:
			if _armed[i]:
				_armed[i] = false
				player.set_player_color(_swatches[i][1])
		else:
			_armed[i] = true
	var ahit := _nearest(points, _arrows)
	for k in _arrows.size():
		var ai: int = _swatches.size() + k
		if k == ahit:
			if _armed[ai]:
				_armed[ai] = false
				_name_idx = (_name_idx + int(_arrows[k][1]) + NAMES.size()) % NAMES.size()
				_name_label.text = NAMES[_name_idx]
				player.set_player_name(NAMES[_name_idx])
		else:
			_armed[ai] = true


## Index of the item within TOUCH_R of any of the points, or -1.
func _nearest(points: Array[Vector3], items: Array) -> int:
	var best := -1
	var best_d := TOUCH_R
	for k in items.size():
		var p: Vector3 = (items[k][0] as Node3D).global_position
		for pt in points:
			var d := pt.distance_to(p)
			if d < best_d:
				best_d = d
				best = k
	return best
