extends RigidBody3D
## Предмет для нейро-монков и игрока: банан, кубик или мячик.
## Бот берёт его ладонью (nn_monke.gd), игрок — грипом / E, как рэгдолла (statue.gd).

@export_enum("banana", "cube", "ball") var kind := "cube"
@export var tint := Color(0.95, 0.8, 0.2)

var holder: Node3D = null   # кто держит (бот) или null
var _player_held := false

var _grab_local := Vector3.ZERO


func _ready() -> void:
	add_to_group("item")
	add_to_group("loose_body")   # игрок может шлёпать и отталкиваться
	add_to_group("grabbable")    # и хватать: try_grab / drag_grab / release_grab
	collision_layer = 1
	collision_mask = 1
	contact_monitor = true
	max_contacts_reported = 4
	linear_damp = 0.12
	angular_damp = 0.9
	can_sleep = true
	mass = 0.12 if kind == "banana" else (0.25 if kind == "cube" else 0.15)
	if get_child_count() == 0:
		_build()


func _build() -> void:
	var cs := CollisionShape3D.new()
	var mesh := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint if kind != "banana" else Color(0.98, 0.84, 0.2)
	mat.roughness = 0.85
	mesh.material_override = mat
	if kind == "ball":
		var sp := SphereShape3D.new()
		sp.radius = 0.09
		cs.shape = sp
		var sm := SphereMesh.new()
		sm.radius = 0.09
		sm.height = 0.18
		mesh.mesh = sm
	elif kind == "banana":
		var bx := BoxShape3D.new()
		bx.size = Vector3(0.30, 0.10, 0.07)
		cs.shape = bx
		var bm := BoxMesh.new()
		bm.size = Vector3(0.30, 0.10, 0.07)
		mesh.mesh = bm
	else:
		var bx := BoxShape3D.new()
		bx.size = Vector3(0.18, 0.18, 0.18)
		cs.shape = bx
		var bm := BoxMesh.new()
		bm.size = Vector3(0.18, 0.18, 0.18)
		mesh.mesh = bm
	mesh.material_override = mat
	add_child(cs)
	add_child(mesh)


## Название для задания/метки.
func title() -> String:
	return {"banana": "банан", "cube": "кубик", "ball": "мячик"}.get(kind, "предмет")


## В руках у кого-то (бот или игрок) — брать нельзя.
func is_taken() -> bool:
	return holder != null or _player_held


## Бот взял.
func hold_by(n: Node3D) -> void:
	holder = n
	_player_held = false


## Бот отпустил.
func release_from(n: Node3D) -> void:
	if holder == n:
		holder = null


# ---- игрок (тот же протокол, что у statue.gd) ----

func try_grab(_hand: int, at: Vector3, _aim: Basis) -> bool:
	if holder != null or _player_held:
		return false
	_player_held = true
	collision_layer = 2  # вне маски хватов игрока, чтобы не толкать его риг
	_grab_local = to_local(at)
	gravity_scale = 0.4
	sleeping = false
	return true


func drag_grab(_hand: int, target: Vector3, dt: float) -> void:
	var goal := target - global_transform.basis * _grab_local
	var v := (goal - global_position) / maxf(dt, 0.001)
	linear_velocity = v.limit_length(14.0)
	angular_velocity *= 0.8
	sleeping = false


func release_grab(_hand: int) -> void:
	if not _player_held:
		return
	_player_held = false
	collision_layer = 1
	gravity_scale = 1.0
	linear_velocity = linear_velocity.limit_length(12.0)
