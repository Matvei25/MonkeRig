extends Node3D
## A real mirror: a SubViewport camera is placed at the player's head reflected across the mirror
## plane and looks back out; the image is drawn on a quad with the U axis flipped.
## Local +Z is the mirror's front (where the viewer stands).
## Everything of the mirror itself (frame, backing, glass quad) lives on render layer 2, which the
## mirror camera does not see (cull_mask = 1), so the glass never reflects itself.

@export var width := 1.8
@export var height := 2.2
@export var view_size := 720  # vertical resolution of the reflection

const LAYER_MIRROR := 2

var _sub: SubViewport
var _cam: Camera3D
var _quad: MeshInstance3D
var _player


func _ready() -> void:
	_build()


func _build() -> void:
	# backing + frame (layer 2)
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.30, 0.20, 0.12)
	wood.roughness = 1.0
	var back := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width + 0.16, height + 0.16, 0.06)
	bm.material = wood
	back.mesh = bm
	back.position = Vector3(0, 0, -0.035)
	back.layers = LAYER_MIRROR
	add_child(back)

	# the glass
	_sub = SubViewport.new()
	_sub.size = Vector2i(int(view_size * width / height), view_size)
	_sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub.own_world_3d = false
	add_child(_sub)

	_cam = Camera3D.new()
	_cam.fov = 70.0
	_cam.cull_mask = 1  # world + players, no mirror parts (layer 2)
	_cam.near = 0.03
	_sub.add_child(_cam)
	_cam.current = true

	_quad = MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(width, height)
	_quad.mesh = qm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _sub.get_texture()
	mat.uv1_scale = Vector3(-1, 1, 1)
	mat.uv1_offset = Vector3(1, 0, 0)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	_quad.material_override = mat
	_quad.layers = LAYER_MIRROR
	add_child(_quad)

	# collider so you can't walk through the glass
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(width, height, 0.08)
	cs.shape = bs
	body.add_child(cs)
	add_child(body)


func _process(_dt: float) -> void:
	if _player == null or not is_instance_valid(_player):
		_player = get_tree().get_first_node_in_group("player")
	if _player == null:
		return
	var cam_t: Transform3D = _player.head_transform()
	var n := global_transform.basis.z.normalized()  # front normal
	var to_cam := cam_t.origin - global_position
	var side := to_cam.dot(n)
	if side <= 0.05:  # viewer behind the mirror
		return
	# reflect the view across the plane
	var rpos := cam_t.origin - 2.0 * side * n
	var fwd := -cam_t.basis.z
	var rf := fwd - 2.0 * fwd.dot(n) * n
	var ru := cam_t.basis.y - 2.0 * cam_t.basis.y.dot(n) * n
	_cam.global_position = rpos
	_cam.look_at(rpos + rf, ru)
