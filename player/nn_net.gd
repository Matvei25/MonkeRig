extends RefCounted
## Маленькая MLP-сетка для нейроэволюции: веса живут одним плоским массивом,
## поэтому скрещивание = обмен кусками массива, мутация = шум в генах.
## Топология по умолчанию 17 → 16 → 16 → 4 (ходок), но её можно задать свою из JSON
## (sizes). tanh на всех слоях.

var sizes: Array = [17, 16, 16, 4]

var p := PackedFloat32Array()   # все веса + смещения подряд
var off := []                   # [w_start, b_start, nin, nout] на слой

func _init(sizes_in = null) -> void:
	if sizes_in != null:
		sizes = sizes_in
	_layout()

func _layout() -> void:
	off = []
	var n := 0
	for i in sizes.size() - 1:
		var nin: int = sizes[i]
		var nout: int = sizes[i + 1]
		off.append([n, n + nin * nout, nin, nout])
		n += nin * nout + nout
	var old := p
	p = PackedFloat32Array()
	p.resize(n)
	for i in min(old.size(), n):
		p[i] = old[i]

func randomize_weights(rng: RandomNumberGenerator) -> void:
	for o in off:
		var w0: int = o[0]
		var b0: int = o[1]
		var scale := sqrt(2.0 / float(o[2]))
		for k in o[2] * o[3]:
			p[w0 + k] = rng.randfn(0.0, scale)
		for k in o[3]:
			p[b0 + k] = 0.0

func forward(x: Array) -> Array:
	var cur: Array = x
	for o in off:
		var w0: int = o[0]
		var b0: int = o[1]
		var nin: int = o[2]
		var nout: int = o[3]
		var out: Array = []
		out.resize(nout)
		for j in nout:
			var s: float = p[b0 + j]
			for k in nin:
				s += cur[k] * p[w0 + k * nout + j]
			out[j] = tanh(s)
		cur = out
	return cur

func clone():
	var n = get_script().new()
	n.p = p.duplicate()
	return n

## Скрещивание: каждый ген берётся у одного из родителей.
func recombine(other, rng: RandomNumberGenerator):
	var n = clone()
	for i in p.size():
		if rng.randf() < 0.5:
			n.p[i] = other.p[i]
	return n

func mutate(rng: RandomNumberGenerator, rate: float, strength: float) -> void:
	for i in p.size():
		var r := rng.randf()
		if r < rate * 0.05:
			p[i] = rng.randfn(0.0, 1.0)   # редкий полный сброс гена
		elif r < rate:
			p[i] += rng.randfn(0.0, strength)

func save_json(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"sizes": sizes, "p": Array(p)}))
	f.close()

static func load_json(path: String):
	if not FileAccess.file_exists(path):
		return null
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY or not d.has("p"):
		return null
	if d.has("sizes"):
		var n = load("res://player/nn_net.gd").new(Array(d["sizes"]).map(func(v): return int(v)))
		for i in min(d["p"].size(), n.p.size()):
			n.p[i] = float(d["p"][i])
		return n
	var n2 = load("res://player/nn_net.gd").new()
	for i in min(d["p"].size(), n2.p.size()):
		n2.p[i] = float(d["p"][i])
	return n2
