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

var _last: Array = []   # [[x, y], ...] по слоям для reinforce()

func forward(x: Array) -> Array:
	var cur: Array = x
	_last = []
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
		_last.append([cur, out])
		cur = out
	return cur

## Награда (amount > 0) — закрепляем то, что сеть только что сделала;
## наказание (amount < 0) — отучаемся от этого. Геббовское подкрепление.
func reinforce(amount: float) -> void:
	for li in off.size():
		if li >= _last.size():
			break
		var o = off[li]
		var w0: int = o[0]
		var b0: int = o[1]
		var nin: int = o[2]
		var nout: int = o[3]
		var xs: Array = _last[li][0]
		var ys: Array = _last[li][1]
		for j in nout:
			var y: float = ys[j]
			if absf(y) < 0.02:
				continue
			p[b0 + j] = clampf(p[b0 + j] + amount * y, -6.0, 6.0)
			for k in nin:
				var nv: float = p[w0 + k * nout + j] + amount * xs[k] * y
				p[w0 + k * nout + j] = clampf(nv, -6.0, 6.0)

## Большая сетка из маленькой: старые веса копируются в левый верхний угол,
## остальное — мелкий шум. Так обученный ходок становится стартом для мозга побольше.
static func load_expanded(path: String, new_sizes: Array):
	var old = load_json(path)
	var n = load("res://player/nn_net.gd").new(new_sizes)
	if old == null:
		var rng := RandomNumberGenerator.new()
		rng.randomize()
		n.randomize_weights(rng)
		return n
	var rng := RandomNumberGenerator.new()
	rng.seed = 1234
	for o in n.off:
		var w0: int = o[0]
		var b0: int = o[1]
		for k in o[2] * o[3]:
			n.p[w0 + k] = rng.randfn(0.0, 0.05)
	for li in min(old.off.size(), n.off.size()):
		var oo = old.off[li]
		var on = n.off[li]
		var nino: int = oo[2]
		var nouto: int = oo[3]
		var noutn: int = on[3]
		for k in nino:
			for j in nouto:
				n.p[on[0] + k * noutn + j] = old.p[oo[0] + k * nouto + j]
		for j in nouto:
			n.p[on[1] + j] = old.p[oo[1] + j]
	return n

func clone():
	var n = get_script().new(sizes)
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
