extends SceneTree
## Скелетний риг важкого (HeavyRig): частини на місці, скелет зібраний, ноги на підлозі,
## вибір анімації — чиста функція від стану Sim, і риг нічого в Sim не змінює.

const IDLE := {"move_x": 0.0, "jump": false}

var failures := 0


func _init() -> void:
	# 1. Частини існують, завантажуються і мають mip-рівні (риг зменшує їх у 2–3 рази)
	_check(HeavyRig.parts_available(), "усі частини є в %s" % HeavyRig.PARTS_DIR)
	var textures: Array[String] = [str(HeavyRig.OPEN_HAND.tex)]
	for b in HeavyRig.BONES:
		textures.append(str(b.tex))
	for t in textures:
		var path := HeavyRig.PARTS_DIR + t + ".png"
		_check(load(path) is Texture2D, "%s завантажується" % t)
		var cfg := ConfigFile.new()
		var ok: bool = cfg.load(path + ".import") == OK and cfg.get_value("params", "mipmaps/generate", false)
		_check(ok, "%s імпортується з mip-рівнями" % t)

	# 2. Скелет: усі кістки — Bone2D під Skeleton2D, корінь у тазі; кожна частина в шарах рівно раз
	var rig := HeavyRig.new()
	_check(rig.bone_names().size() == HeavyRig.BONES.size(), "кісток %d" % rig.bone_names().size())
	var hips := rig.bone("hips")
	_check(hips != null and hips.get_parent() is Skeleton2D, "корінь — таз під Skeleton2D")
	for b in HeavyRig.BONES:
		var bn := rig.bone(b.name)
		var parent_ok: bool = b.parent == "" or (bn != null and bn.get_parent() == rig.bone(b.parent))
		_check(bn is Bone2D and parent_ok, "кістка %s під %s" % [b.name, b.parent])
		_check(HeavyRig.LAYERS.count(b.name) == 1, "%s у шарах рівно раз" % b.name)
	var torso_layer := HeavyRig.LAYERS.find("torso")
	for n in HeavyRig.LAYERS:
		if n.ends_with("_far"):
			_check(HeavyRig.LAYERS.find(n) < torso_layer, "%s позаду тулуба" % n)
		elif n.begins_with("upper_arm_near") or n.begins_with("forearm_near") or n.begins_with("hand_near"):
			_check(HeavyRig.LAYERS.find(n) > torso_layer, "%s попереду тулуба" % n)

	# 3. Масштаб: у стійці підошви на підлозі, силует ≈ хітбокс по висоті (трохи вищий — можна)
	var heavy_h: float = Sim.BODIES[Sim.HEAVY].h
	_check(absf(rig.sole_y()) < 0.01, "у стійці стоїть на підлозі (%.3f)" % rig.sole_y())
	var rect := rig.visual_rect()
	_check(rect.size.y > heavy_h * 0.95 and rect.size.y < heavy_h * 1.3,
			"зріст рига %.1f од. при хітбоксі %.0f" % [rect.size.y, heavy_h])
	_check(absf(rect.end.y) < 0.6, "низ рига біля підлоги (%.2f)" % rect.end.y)

	# 4. Вибір анімації від стану
	var sim := Sim.new(LevelData.test_level())
	for t in 60:
		sim.step([IDLE, IDLE])
	var p := sim.players[Sim.HEAVY]
	var q := sim.players[Sim.LIGHT]
	sim.bell.holder = -1
	_check(HeavyRig.body_anim(p) == HeavyRig.ANIM_IDLE, "стоїть — стійка")
	p.vx = 60.0
	_check(HeavyRig.body_anim(p) == HeavyRig.ANIM_RUN, "біжить — біг")
	p.vx = -60.0
	_check(HeavyRig.body_anim(p) == HeavyRig.ANIM_RUN, "біжить ліворуч — біг")
	p.vx = 0.0
	p.on_ground = false
	p.vy = -200.0
	_check(HeavyRig.body_anim(p) == HeavyRig.ANIM_JUMP, "летить угору — стрибок")
	p.vy = 150.0
	_check(HeavyRig.body_anim(p) == HeavyRig.ANIM_FALL, "летить униз — падіння")
	p.on_ground = true
	p.vy = 0.0
	_check(HeavyRig.arms_anim(sim, p) == HeavyRig.ARMS_FREE, "руки вільні")
	q.standing_on = p.id
	_check(HeavyRig.arms_anim(sim, p) == HeavyRig.ARMS_CARRY, "легкий на голові — руки страхують")
	p.grip_rope = 0
	_check(HeavyRig.arms_anim(sim, p) == HeavyRig.ARMS_ROPE, "тримає канат (v2) — руки вперед, відхилився назад")
	p.grip_rope = -1
	sim.bell.holder = p.id
	_check(HeavyRig.arms_anim(sim, p) == HeavyRig.ARMS_BELL, "гиря в руках")
	p.aiming = true
	_check(HeavyRig.arms_anim(sim, p) == HeavyRig.ARMS_AIM, "приціл кидка — руки над головою")

	# 5. Детермінізм: той самий стан — та сама анімація; риг нічого в Sim не змінює
	var before := _snapshot(sim)
	var anims := [HeavyRig.body_anim(p), HeavyRig.arms_anim(sim, p)]
	for i in 120:
		var ev: Array[Dictionary] = []
		if i == 10:
			ev = [{"type": "land", "id": p.id, "speed": 400.0}]
		elif i == 50:
			ev = [{"type": "bump", "id": p.id, "target": -1}]
		rig.on_events(ev, p.id)
		p.vx = 60.0 if i < 80 else 0.0
		rig.animate(sim, p, Sim.STEP)
		p.vx = 0.0
	_check(_snapshot(sim) == before, "анімація рига не змінює стан Sim")
	_check([HeavyRig.body_anim(p), HeavyRig.arms_anim(sim, p)] == anims, "вибір анімації повторюваний")

	# 6. Ноги на підлозі й у присіді після приземлення, і в бігу
	p.aiming = false
	sim.bell.holder = -1
	q.standing_on = -1
	rig.reset()
	rig.on_events([{"type": "land", "id": p.id, "speed": 500.0}] as Array[Dictionary], p.id)
	for i in 6:
		rig.animate(sim, p, Sim.STEP)
	_check(absf(rig.sole_y()) < 0.01, "у присіді після приземлення стоїть на підлозі (%.3f)" % rig.sole_y())
	p.vx = 80.0
	for i in 20:
		rig.animate(sim, p, Sim.STEP)
	_check(absf(rig.sole_y()) < 0.01, "у бігу опорна нога на підлозі (%.3f)" % rig.sole_y())
	rig.free()

	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _snapshot(w: Sim) -> String:
	return var_to_str([w.players.map(func(pl): return pl.to_array()), w.bell.to_array(), w.tick])


func _check(cond: bool, msg: String) -> void:
	if cond:
		print("  ✓ ", msg)
	else:
		failures += 1
		printerr("  ✗ ", msg)
