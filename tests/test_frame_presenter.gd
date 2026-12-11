extends SceneTree
## FramePresenter на синтетичних записах тіку (P7 крок 6, ADR-0015): без мережі й без кроків Sim. Перевіряє подачу
## побічних ефектів при rollback: косметичні події — одразу, з дедупом при повторі, запізнілі з повтору — лише свіжі,
## зниклі після відкату не відкликаються; важливі (room_complete, exit_open) — лише з остаточного прогону кадру,
## рівно раз; межа кімнати; локальна гра й lockstep — усе в тому ж тіку, як раніше.
## Інтеграційно (два ПК під затримкою) — tests/test_rollback_frames.gd.
##
## Запуск: tools/test.sh

var failures := 0
var _flow: GameFlow


func _init() -> void:
	var loader := func(_index: int) -> LevelData:
		return LevelData.test_level()
	_flow = GameFlow.new(loader, 1, 0)
	_test_cosmetic_dedup()
	_test_cosmetic_replay_only()
	_test_cosmetic_vanished()
	_test_cosmetic_key_fields()
	_test_cosmetic_content_fields()
	_test_cosmetic_shifted_ordinal()
	_test_important_pending_then_confirmed()
	_test_pending_keep()
	_test_replay_room_change()
	_test_important_replay_only()
	_test_important_vanished()
	_test_important_predicted_right()
	_test_room_boundary()
	_test_local()
	_test_reset()
	print("OK: усі тести пройшли" if failures == 0 else "ПРОВАЛЕНО: %d" % failures)
	quit(failures)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("  ✗ " + msg)


func _presenter() -> FramePresenter:
	var pr := FramePresenter.new()
	pr.show_room(_flow)
	return pr


## Синтетичний запис кадру (формат RollbackSession.effects).
func _rec(frame: int, replay: bool, confirmed: bool, events: Array, room_started: bool = false) -> Dictionary:
	var ev: Array[Dictionary] = []
	ev.assign(events)
	return {"frame": frame, "replay": replay, "confirmed": confirmed, "events": ev,
			"result": {"stepped": true, "room_started": room_started, "restarted": false, "pause_changed": false,
			"applied": []}}


## Тік: записи → план; повертає показані події як рядки "кадр:тип:id".
func _tick(pr: FramePresenter, records: Array, confirmed: int) -> Array[String]:
	var recs: Array[Dictionary] = []
	recs.assign(records)
	var plan := pr.present(_flow, recs, confirmed)
	var out: Array[String] = []
	for fr: Dictionary in plan.frames:
		for e: Dictionary in fr.events:
			out.append("%d:%s:%d" % [int(fr.frame), String(e.type), int(e.id)])
	return out


func _ev(type: String, id: int, extra: Dictionary = {}) -> Dictionary:
	var e := {"type": type, "id": id}
	e.merge(extra)
	return e


## Косметична подія з передбачення й та сама в повторі — показана один раз.
func _test_cosmetic_dedup() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(10, false, false, [_ev("jump", 1)])], 8)
	var b := _tick(pr, [_rec(10, true, true, [_ev("jump", 1)]), _rec(11, false, false, [])], 10)
	_check(a == ["10:jump:1"] and b.is_empty(), "косметика: передбачення + повтор — один показ (%s, %s)" % [a, b])


## Косметична подія лише в повторі: свіжий кадр — показана один раз (і не вдруге в наступному повторі);
## кадр старший за LATE_EFFECT_FRAMES — не показана.
func _test_cosmetic_replay_only() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(20, false, false, [])], 18)
	var b := _tick(pr, [_rec(20, true, false, [_ev("land", 0, {"speed": 300.0})]), _rec(21, false, false, [])], 19)
	var c := _tick(pr, [_rec(20, true, true, [_ev("land", 0, {"speed": 310.0})]), _rec(21, true, false, []),
			_rec(22, false, false, [])], 20)
	_check(a.is_empty() and b == ["20:land:0"] and c.is_empty(),
			"косметика лише в повторі: один показ (%s, %s, %s)" % [a, b, c])
	var old := 40 - FramePresenter.LATE_EFFECT_FRAMES - 1
	var d := _tick(pr, [_rec(old, true, false, [_ev("bump", 1, {"target": 0})]),
			_rec(40 - FramePresenter.LATE_EFFECT_FRAMES, true, false, [_ev("fell", 1)]), _rec(40, false, false, [])], 30)
	_check(d == ["%d:fell:1" % (40 - FramePresenter.LATE_EFFECT_FRAMES)],
			"косметика з повтору старшого кадру не показується, на межі вікна — показується (%s)" % [d])


## Косметична подія лише в передбаченні, зникла після відкату — показана раз і не відкликається (нічого не
## «знімається» й не показується вдруге).
func _test_cosmetic_vanished() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(30, false, false, [_ev("bump", 0, {"target": 1})])], 28)
	var b := _tick(pr, [_rec(30, true, true, []), _rec(31, false, false, [])], 30)
	var c := _tick(pr, [_rec(32, false, true, [])], 32)
	_check(a == ["30:bump:0"] and b.is_empty() and c.is_empty(), "косметика зникла після відкату — лише перший показ")


## Ключ дедупу розрізняє однотипні події кадру за index (двері): у повторі нові двері показуються, старі — ні.
func _test_cosmetic_key_fields() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(5, false, false, [_ev("door_open", -1, {"index": 1, "letter": 0})])], 3)
	var b := _tick(pr, [_rec(5, true, true, [_ev("door_open", -1, {"index": 0, "letter": 0}),
			_ev("door_open", -1, {"index": 1, "letter": 0})]), _rec(6, false, false, [])], 5)
	var shown: Array = []
	var recs: Array[Dictionary] = []
	recs.assign([_rec(7, true, false, [_ev("door_open", -1, {"index": 0, "letter": 0})])])
	for fr: Dictionary in pr.present(_flow, recs, 5).frames:
		shown.append_array(fr.events)
	_check(a == ["5:door_open:-1"] and b == ["5:door_open:-1"] and shown.size() == 1,
			"дедуп за index: у повторі показано лише нові двері (%s, %s)" % [a, b])


## Поля змісту в ключі: батіг промахнувся в передбаченні й влучив у кільце в повторі — друга подія нова й
## показується; та сама подія з іншою дробовою швидкістю приземлення — ні.
func _test_cosmetic_content_fields() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(5, false, false, [_ev("whip", 0, {"hit": false, "ring": -1, "dir": Vector2(1, 0)}),
			_ev("land", 1, {"speed": 200.0, "heavy": false})])], 3)
	var b := _tick(pr, [_rec(5, true, true, [_ev("whip", 0, {"hit": true, "ring": 2, "dir": Vector2(0.9, 0.1)}),
			_ev("land", 1, {"speed": 201.5, "heavy": false})]), _rec(6, false, false, [])], 5)
	var c := _tick(pr, [_rec(6, true, true, [_ev("land", 1, {"speed": 400.0, "heavy": true})]),
			_rec(7, false, false, [])], 6)
	_check(a == ["5:whip:0", "5:land:1"] and b == ["5:whip:0"] and c == ["6:land:1"],
			"ключ із полями змісту: влучання після промаху й важке приземлення — нові події (%s %s %s)" % [a, b, c])


## Зсув порядкового номера: у повторі перед уже показаною подією з'явилась ще одна з тим самим ключем — показується
## саме нова (її вміст), а не вдруге стара.
func _test_cosmetic_shifted_ordinal() -> void:
	var pr := _presenter()
	var old_e := _ev("land", 0, {"speed": 100.0, "drop": 1.0})
	var new_e := _ev("land", 0, {"speed": 300.0, "drop": 9.0})
	_tick(pr, [_rec(8, false, false, [old_e])], 6)
	var recs: Array[Dictionary] = []
	recs.assign([_rec(8, true, true, [new_e.duplicate(), old_e.duplicate()]), _rec(9, false, false, [])])
	var shown: Array[Dictionary] = []
	for fr: Dictionary in pr.present(_flow, recs, 8).frames:
		shown.append_array(fr.events)
	_check(shown.size() == 1 and float(shown[0].speed) == 300.0,
			"зсув порядкового номера: показано нову подію, а не стару (%s)" % [shown])


## room_complete чекає підтвердження з нового запису, далі повтор із confirmed і тією самою подією — рівно один
## показ (з повтору, з late — запізненням до найновішого кадру).
func _test_important_pending_then_confirmed() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(100, false, false, [_ev("room_complete", 0)])], 98)
	var recs: Array[Dictionary] = []
	recs.assign([_rec(100, true, true, [_ev("room_complete", 0)]), _rec(101, true, false, []),
			_rec(102, false, false, [])])
	var plan := pr.present(_flow, recs, 100)
	var b: Array[String] = []
	var late := -1
	for fr: Dictionary in plan.frames:
		for e: Dictionary in fr.events:
			b.append("%d:%s" % [int(fr.frame), String(e.type)])
			late = int(fr.late)
	var c := _tick(pr, [_rec(103, false, true, [])], 103)
	_check(a.is_empty() and b == ["100:room_complete"] and late == 2 and c.is_empty() and pr.pending_frames() == 0,
			"черга + остаточний повтор із тією самою подією — один показ (%s, late %d, %s)" % [b, late, c])


## PENDING_KEEP_FRAMES: підтвердження не прийшло (сесія обірвалась), кадр подій давно позаду — черга прибрана, і
## пізніше підтвердження подію вже не показує.
func _test_pending_keep() -> void:
	var pr := _presenter()
	_tick(pr, [_rec(200, false, false, [_ev("exit_open", 0)])], -1)
	var a := _tick(pr, [_rec(200 + FramePresenter.PENDING_KEEP_FRAMES, false, false, [])], -1)
	var kept := pr.pending_frames()
	var b := _tick(pr, [_rec(201 + FramePresenter.PENDING_KEEP_FRAMES, false, false, [])], -1)
	var dropped := pr.pending_frames()
	var c := _tick(pr, [_rec(202 + FramePresenter.PENDING_KEEP_FRAMES, false, true, [])],
			202 + FramePresenter.PENDING_KEEP_FRAMES)
	_check(a.is_empty() and kept == 1 and b.is_empty() and dropped == 0 and c.is_empty(),
			"PENDING_KEEP_FRAMES: на межі ще тримається (%d), далі прибрано (%d), показу немає" % [kept, dropped])


## Зміна sim лише в повторі: перезапуск тієї самої кімнати — REBIND, вибір іншої — ROOM; межа _room_from — кадр
## запису з room_started: події раніших кадрів тіку й черга старої кімнати не показуються, з межі — показуються.
func _test_replay_room_change() -> void:
	var loader := func(_index: int) -> LevelData:
		return LevelData.test_level()
	var flow := GameFlow.new(loader, 2, 0)
	var pr := FramePresenter.new()
	pr.show_room(flow)
	_tick_flow(pr, flow, [_rec(300, false, false, [_ev("exit_open", 0)])], 298)
	flow.apply_command(NetProtocol.Cmd.RESTART)
	var r1 := _tick_flow(pr, flow, [_rec(300, true, false, [_ev("exit_open", 0), _ev("jump", 0)]),
			_rec(301, true, false, [_ev("jump", 1)], true), _rec(302, false, false, [_ev("land", 1, {"speed": 9.0})])],
			300)
	var c1 := _tick_flow(pr, flow, [_rec(303, false, true, [])], 303)
	_check(r1.room == FramePresenter.Room.REBIND and r1.shown == ["301:jump:1", "302:land:1"] and c1.shown.is_empty()
			and pr.shown_sim == flow.sim and pr.pending_frames() == 0,
			"повтор із перезапуском: REBIND, події до межі не показані (%s, %s)" % [r1.shown, c1.shown])
	_tick_flow(pr, flow, [_rec(310, false, false, [_ev("room_complete", 0)])], 308)
	flow.apply_command(NetProtocol.Cmd.SELECT_ROOM, 1)
	var r2 := _tick_flow(pr, flow, [_rec(311, true, false, [_ev("jump", 0)], true), _rec(312, false, false, [])], 310)
	var c2 := _tick_flow(pr, flow, [_rec(313, false, true, [])], 313)
	_check(r2.room == FramePresenter.Room.ROOM and r2.shown == ["311:jump:0"] and c2.shown.is_empty()
			and pr.shown_room == 1 and pr.pending_frames() == 0,
			"повтор із вибором кімнати: ROOM, room_complete старої кімнати не показаний (%s, %s)" % [r2.shown, c2.shown])


## Тік над власним flow: {room, shown — "кадр:тип:id"}.
func _tick_flow(pr: FramePresenter, flow: GameFlow, records: Array, confirmed: int) -> Dictionary:
	var recs: Array[Dictionary] = []
	recs.assign(records)
	var plan := pr.present(flow, recs, confirmed)
	var shown: Array[String] = []
	for fr: Dictionary in plan.frames:
		for e: Dictionary in fr.events:
			shown.append("%d:%s:%d" % [int(fr.frame), String(e.type), int(e.id)])
	return {"room": plan.room, "shown": shown}


## room_complete лише в повторі: показаний рівно раз, коли кадр підтверджено. Остаточний прогін у повторі
## (confirmed) — одразу в тому ж тіку.
func _test_important_replay_only() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(50, false, false, [])], 48)
	var b := _tick(pr, [_rec(50, true, false, [_ev("room_complete", 0)]), _rec(51, false, false, [])], 49)
	var c := _tick(pr, [_rec(52, false, false, [])], 50)
	var d := _tick(pr, [_rec(53, false, false, [])], 52)
	_check(a.is_empty() and b.is_empty() and c == ["50:room_complete:0"] and d.is_empty()
			and pr.pending_frames() == 0, "room_complete лише в повторі — рівно раз після підтвердження (%s %s %s %s)"
			% [a, b, c, d])
	var pr2 := _presenter()
	_tick(pr2, [_rec(60, false, false, [])], 58)
	var e := _tick(pr2, [_rec(60, true, true, [_ev("exit_open", 1), _ev("star", 1, {"index": 0})]),
			_rec(61, false, false, [_ev("jump", 0)])], 60)
	var f := _tick(pr2, [_rec(62, false, false, [])], 61)
	_check(e == ["60:star:1", "60:exit_open:1", "61:jump:0"] and f.is_empty(),
			"важлива подія з остаточного повтору — одразу й по порядку кадрів (%s)" % [e])


## room_complete лише в передбаченні, зник після відкату — не показаний ніколи; повторений знову без підтвердження —
## черга замінюється, а не накопичується.
func _test_important_vanished() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(70, false, false, [_ev("room_complete", 0), _ev("land", 0, {"speed": 100.0})])], 68)
	var b := _tick(pr, [_rec(70, true, false, []), _rec(71, false, false, [])], 69)
	var c := _tick(pr, [_rec(70, true, true, []), _rec(71, true, true, []), _rec(72, false, false, [])], 71)
	var d := _tick(pr, [_rec(73, false, true, [])], 73)
	_check(a == ["70:land:0"] and b.is_empty() and c.is_empty() and d.is_empty() and pr.pending_frames() == 0,
			"room_complete лише в передбаченні — не показаний ніколи (%s %s %s %s)" % [a, b, c, d])


## Передбачення було правильне (повтору немає): важлива подія показується в тіку, де кадр підтвердився, і раніше
## за події новіших кадрів цього тіку.
func _test_important_predicted_right() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(80, false, false, [_ev("exit_open", 0)])], 78)
	var b := _tick(pr, [_rec(81, false, false, [_ev("jump", 1)])], 79)
	var c := _tick(pr, [_rec(82, false, false, [_ev("jump", 0)])], 81)
	var d := _tick(pr, [_rec(83, false, false, [])], 83)
	_check(a.is_empty() and b == ["81:jump:1"] and c == ["80:exit_open:0", "82:jump:0"] and d.is_empty(),
			"правильне передбачення — показ після підтвердження (%s %s %s %s)" % [a, b, c, d])


## Межа кімнати: відкладена важлива подія старої кімнати й косметика старих кадрів із повтору не показуються після
## кадру, що почав нову кімнату.
func _test_room_boundary() -> void:
	var pr := _presenter()
	var a := _tick(pr, [_rec(90, false, false, [_ev("exit_open", 0)])], 88)
	var b := _tick(pr, [_rec(91, true, false, [_ev("jump", 0)]), _rec(92, true, false, [_ev("jump", 1)], true),
			_rec(93, false, false, [_ev("land", 1, {"speed": 50.0})])], 89)
	var c := _tick(pr, [_rec(94, false, true, [])], 94)
	_check(a.is_empty() and b == ["92:jump:1", "93:land:1"] and c.is_empty() and pr.pending_frames() == 0,
			"межа кімнати: події старої кімнати не показуються (%s %s %s)" % [a, b, c])


## Локальна гра / lockstep: запис без номера кадру, confirmed — усі події (і важливі) в тому ж тіку, той самий
## масив, без дедупу між тіками (однакові події двох кадрів — обидві).
func _test_local() -> void:
	var pr := _presenter()
	var events: Array[Dictionary] = [_ev("jump", 0), _ev("exit_open", 0), _ev("room_complete", 0)]
	var rec := {"frame": -1, "replay": false, "confirmed": true, "events": events,
			"result": {"stepped": true, "room_started": false, "restarted": false, "pause_changed": false,
			"applied": [{"slot": 0, "cmd": NetProtocol.Cmd.PAUSE, "arg": 0, "changed": true}]}}
	var recs: Array[Dictionary] = [rec]
	var plan := pr.present(_flow, recs)
	var plan2 := pr.present(_flow, recs)
	var ok: bool = plan.frames.size() == 1 and is_same(plan.frames[0].events, events) and plan.frames[0].new \
			and plan.frames[0].stepped and (plan.frames[0].applied as Array).size() == 1
	ok = ok and plan2.frames.size() == 1 and is_same(plan2.frames[0].events, events)
	_check(ok, "локальна гра: усі події й команди в тому ж тіку, як раніше")
	# Тік без кадру (пауза онлайн, сон) — порожній план
	var empty: Array[Dictionary] = []
	_check((pr.present(_flow, empty).frames as Array).is_empty(), "тік без записів — порожній план")


## reset_effects (нова сесія): номери кадрів з нуля, пам'ять дедупу й черга старої сесії не заважають.
func _test_reset() -> void:
	var pr := _presenter()
	_tick(pr, [_rec(3, false, false, [_ev("jump", 0), _ev("room_complete", 0)])], 1)
	pr.reset_effects()
	var a := _tick(pr, [_rec(3, false, false, [_ev("jump", 0)])], 3)
	_check(a == ["3:jump:0"] and pr.pending_frames() == 0, "reset_effects: нова сесія з тими самими кадрами (%s)" % [a])
