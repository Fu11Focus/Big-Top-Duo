class_name FramePresenter
extends RefCounted
## Що з тіку джерела кадрів показати гравцю (P7 кроки 5–6, ADR-0015): чиста логіка без вузлів, її використовують
## main.gd (_physics_process) і tests/test_rollback_frames.gd, tests/test_frame_presenter.gd. Пам'ятає, яку sim і
## кімнату зараз показує гра, які косметичні події вже показано і які важливі події чекають підтвердження кадру.
##
## present(flow, records, confirmed) повертає план тіку в порядку виконання:
## 1. room — що зробити з показаною sim, до будь-яких подій: NONE; ROOM — нова кімната (новий, не повторений запис
##    почав кімнату або повтор rollback змінив кімнату): main робить _on_room_started (і _on_restarted, якщо
##    restarted); REBIND — flow.sim новий об'єкт тієї самої кімнати (відкат через перезапуск чи вибір кімнати, повтор
##    знову створив Sim): лише перечитати посилання, без скидання камери, тостів і візуального стану.
##    Події кадрів читають flow.sim після тіку (рівень, полиці, зірки), тож sim синхронізується раніше за події.
## 2. frames — показані кадри по порядку: [{frame, new — запис уперше симульованого кадру (не повтор і не досилання),
##    applied — застосовані команди (для CommandTracker), stepped — новий кадр, де Sim ступив, events — що показати,
##    late — на скільки кадрів кадр подій старший за найновіший симульований (0 — новий кадр, локальна гра)}].
##    applied і stepped — лише з нових записів: кожен кадр сесії вперше симулюється рівно раз, а застосовані команди
##    в повторі ті самі, що й уперше (команди лише з підтверджених кадрів, command_lead), тож команди — рівно раз.
##    Записи повторів і досилання важливих подій ідуть окремими елементами з new = false, applied = [] і
##    stepped = false; у них лише events.
##
## Події Sim ділимо на два класи (таблиця — IMPORTANT_EVENTS):
## - косметичні (squash, частинки, пил, легка й середня вібрація, трясіння камери): показуються одразу при першій
##   появі, і в передбаченому кадрі, і в повторі. Дедуп — за ключем (кадр, тип, id, index, target, board, crate,
##   side, порядковий номер однакових у кадрі): та сама подія в повторі вдруге не показується. Подія, що вперше
##   з'явилась у повторі, показується, лише якщо її кадр не старший за LATE_EFFECT_FRAMES від найновішого
##   симульованого. Подія, що зникла після відкату, не відкликається (ADR-0015, як у GGPO).
## - важливі (тости, прогрес номера, сильна вібрація обом, конфеті): лише з остаточного прогону кадру — рівно раз.
##   Запис із confirmed = true симульовано вже зі справжнім вводом обох (RollbackSession: кадр ≤ remote_confirmed,
##   повтор, якщо був потрібен, уже зроблено), і цей кадр більше не повториться — його важливі події показуються
##   одразу. Запис без підтвердження кладе свої важливі події в чергу кадру, замінюючи попередні (повтор, де події
##   вже немає, стирає її з черги); черга кадру показується, коли confirmed_frame сесії дійде до нього, а наступний
##   повтор цього кадру її замінює. Затримка — не більше за ліміт передбачення (≤ MAX_PREDICTION кадрів).
##   Локальна гра й lockstep: кожен запис confirmed і з frame = −1 — усі події показуються в тому ж тіку, як і раніше.
##
## Межа кімнати: події кадрів раніше за останній кадр, що почав кімнату (room_started у будь-якому записі, і в
## повторі), не показуються — вони стосуються попередньої sim (індекси ящиків, полиць і зірок там інші). Межі кімнат
## після відкату не зсуваються: команди лише з підтверджених кадрів, а перехід після номера — через
## GameFlow.NEXT_ROOM_FRAMES ≫ MAX_PREDICTION кадрів після вже підтвердженого room_complete.
##
## Фінал гри (plan.finished): новий запис із result.finished (GameFlow: відлік після останньої кімнати скінчився)
## дає finished = true, лише якщо «номер виконано» цієї кімнати вже показано з підтвердженого кадру (room_complete —
## важлива подія). Передбачений і потім відкочений room_complete до показу не доходить, тож і фіналу не дає; сам
## перехід настає через NEXT_ROOM_FRAMES ≫ MAX_PREDICTION кадрів після вже підтвердженого room_complete й від
## передбаченого вводу не залежить. Фінал показується в тому ж тіку, що й зміна кімнати: першої кімнати гравець не бачить.
##
## Порядок показу — за кадром, у кадрі — як у sim.events. Пам'ять обмежена вікнами кадрів, Dictionary не обходиться
## там, де порядок важливий (черга показується за відсортованими кадрами).

enum Room { NONE, REBIND, ROOM }

## Важливі події (показ лише з остаточного прогону кадру, рівно раз), за кодом main.gd _feedback і StageFx:
## - room_complete — тост «номер виконано» на весь відлік до наступної кімнати, вібрація обом, конфеті;
##   хибний показ — тост без переходу;
## - exit_open — тост «вихід відчинено».
## Решта подій sim.gd — косметичні: jump, land, land_on_partner, fell, bump, grab, throw, seesaw, seesaw_timed,
## seesaw_miss, poster_broken, star (іскри й легка вібрація; лічильник зірок у HUD читає стан Sim), plate_down,
## plate_up, plate_latch, door_open, door_close, door_push, crate_land, crate_return, dash, dash_go, whip,
## fragile_crack, fragile_break, rope_grip, rope_release, rope_taut, rope_slack, lift_start, lift_stop, lift_push —
## лише squash/частинки/вібрація/трясіння, і запізнення на передбачення (≈ RTT/2) їм шкодить більше, ніж рідкісний
## хибний показ. Тости команд сесії (пауза, перезапуск, вибір кімнати) — з applied нових записів, не з подій.
const IMPORTANT_EVENTS: Array[String] = ["room_complete", "exit_open"]
## Найстаріший кадр (від найновішого симульованого), чию косметичну подію, що вперше з'явилась лише в повторі, ще
## показуємо: 6 кадрів = 100 мс — межа, за якою звук і вібрація вже не пов'язуються з дією. Глибший відкат
## (до MAX_PREDICTION кадрів) інакше вистрілював би пачкою запізнілих звуків старих кадрів.
const LATE_EFFECT_FRAMES := 6
## Страховка пам'яті черги важливих подій: кадр, старший за найновіший на стільки, викидається, навіть якщо
## підтвердження так і не прийшло (сесія обірвалась). Підтверджений кадр відстає від найновішого не більше ніж на
## MAX_PREDICTION + 1 (далі сесія стоїть), тож у грі це не спрацьовує.
const PENDING_KEEP_FRAMES := 4 * RollbackSession.MAX_PREDICTION
## Поля події, що розрізняють однотипні події одного героя в кадрі (дошка, ящик, полиця, ліфт, ціль кидка) або
## змінюють їх показ: ring, hit — батіг влучив у кільце (іскри, сильніша вібрація); tx, ty — яку афішу порвано; heavy —
## важке приземлення (вібрація, трясіння); timed — дошка «в ритм»; blocked — ліфт уперся; dir — напрям ривка чи ліфта;
## riders — кого трусне ліфт чи провислий канат. Промах у передбаченні й влучання в повторі — різні події: друга
## покажеться (якщо свіжа). Дробові поля (швидкість, висота, позиції батога) до ключа не входять (_key): вони
## трохи різняться між прогонами, а та сама подія не має показуватись двічі.
const KEY_FIELDS: Array[String] = ["index", "target", "board", "crate", "side", "ring", "hit", "tx", "ty", "heavy",
		"timed", "blocked", "dir", "riders"]

## Що зараз показано: sim (об'єкт) і номер кімнати.
var shown_sim: Sim
var shown_room := -1

## Найновіший симульований кадр сесії, який бачив presenter (−1 — жодного).
var _newest := -1
## Перший кадр показаної кімнати: події раніших кадрів не показуються.
var _room_from := -1
## Уже показані косметичні події: кадр → {ключ: [повний вміст str(подія), …]}; кадри від _seen_lo.
var _seen := {}
var _seen_lo := 0
## Важливі події непідтверджених кадрів: кадр → [подія].
var _pending := {}
## «Номер виконано» показаної кімнати вже показано з підтвердженого кадру (до зміни кімнати).
var _complete_shown := false


## Гра показала кімнату flow (main.gd _on_room_started).
func show_room(flow: GameFlow) -> void:
	shown_sim = flow.sim
	shown_room = flow.room_index


## Нова сесія чи повернення в локальну гру: номери кадрів починаються знову, пам'ять подій старої сесії — геть.
func reset_effects() -> void:
	_newest = -1
	_room_from = -1
	_seen.clear()
	_seen_lo = 0
	_pending.clear()
	_complete_shown = false


## План тіку (див. опис класу): {"room": Room, "restarted": bool, "finished": bool, "frames": [{frame, new, applied,
## stepped, events, late}]}.
## confirmed — останній підтверджений кадр сесії після тіку (FrameSource.confirmed_frame(); −1 — немає).
## Оновлює shown_sim і shown_room на flow.sim / flow.room_index.
func present(flow: GameFlow, records: Array[Dictionary], confirmed: int = -1) -> Dictionary:
	var room := Room.NONE
	var restarted := false
	var finished := false
	for r in records:
		var f: int = r.frame
		if f < 0:
			continue
		_newest = maxi(_newest, f)
		if r.result.room_started:
			_room_from = maxi(_room_from, f)
	for r in records:
		if not r.replay and r.result.room_started:
			room = Room.ROOM
			restarted = r.result.restarted
			# Фінал — лише після підтвердженого «номер виконано» кімнати, яку зараз показано (до скидання нижче)
			if bool(r.result.get("finished", false)) and _complete_shown:
				finished = true
	if room == Room.NONE and flow.sim != shown_sim:
		# Повтор змінив кімнату без запису, що її почав: знімок відкату вже в кімнаті flow, і кадри до нього — теж у
		# ній, а черга кадрів передбаченої кімнати (вони не раніші за відкат) замінюється повторами — межу не рухаємо
		room = Room.REBIND if flow.room_index == shown_room else Room.ROOM
	if room != Room.NONE:
		show_room(flow)
	if room == Room.ROOM:
		_complete_shown = false
	var entries: Array[Dictionary] = []
	for r in records:
		var entry := _entry(r)
		if entry.new or not (entry.events as Array).is_empty():
			entries.append(entry)
	var frames := _release(confirmed)
	frames.append_array(entries)
	_prune()
	for fr in frames:
		for e: Dictionary in fr.events:
			if String(e.type) == "room_complete":
				_complete_shown = true
	return {"room": room, "restarted": restarted, "finished": finished, "frames": frames}


## Скільки кадрів чекають підтвердження з важливими подіями (для тестів).
func pending_frames() -> int:
	return _pending.size()


## Елемент плану для запису: косметика з дедупом, важливі — одразу (остаточний прогін) чи в чергу.
func _entry(r: Dictionary) -> Dictionary:
	var f: int = r.frame
	var result: Dictionary = r.result
	var is_new: bool = not r.replay
	var applied: Array = result.applied if is_new else []
	var events: Array[Dictionary] = []
	var entry := {"frame": f, "new": is_new, "applied": applied, "stepped": is_new and result.stepped,
			"events": events, "late": maxi(0, _newest - f) if f >= 0 else 0}
	var src: Array = r.events
	# Локальна гра й lockstep: кадр без номера, завжди остаточний — усе як є
	if f < 0:
		entry.events = src
		return entry
	if f < _room_from:
		_pending.erase(f)
		return entry
	var important: Array[Dictionary] = []
	var fresh := is_new or _newest - f <= LATE_EFFECT_FRAMES
	# Косметика за ключами: подій з однаковим ключем показуємо стільки, скільки їх у цьому прогоні понад уже показані;
	# показуються ті, чийого повного вмісту ще не було (у повторі перед наявною подією могла з'явитись нова з тим самим
	# ключем — показати треба нову, а не ще раз стару)
	var seen: Dictionary = _seen.get(f, {})
	var groups := {}
	var order: Array[String] = []
	for i in src.size():
		var e: Dictionary = src[i]
		if IMPORTANT_EVENTS.has(String(e.type)):
			important.append(e)
			continue
		var key := _key(e)
		if not groups.has(key):
			groups[key] = []
			order.append(key)
		(groups[key] as Array).append(i)
	var show := {}
	if fresh:
		for key in order:
			var idx: Array = groups[key]
			var shown: Array = seen.get(key, [])
			var left := shown.duplicate()
			var unmatched: Array = []
			for i: int in idx:
				var full := str(src[i])
				var m := left.find(full)
				if m >= 0:
					left.remove_at(m)
				else:
					unmatched.append(i)
			var extra := idx.size() - shown.size()
			for j in mini(extra, unmatched.size()):
				show[unmatched[j]] = true
				shown.append(str(src[unmatched[j]]))
			if not shown.is_empty():
				seen[key] = shown
	for i in src.size():
		if show.has(i):
			events.append(src[i])
	if not seen.is_empty():
		_seen[f] = seen
	if r.confirmed:
		_pending.erase(f)
		events.append_array(important)
	elif important.is_empty():
		_pending.erase(f)
	else:
		_pending[f] = important
	return entry


## Черга важливих подій кадрів ≤ confirmed — елементи плану по зростанню кадру. Ці кадри старші за всі записи тіку:
## повторений у тіку кадр свою чергу вже замінив, а новий непідтверджений ще не підтверджений.
func _release(confirmed: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if _pending.is_empty():
		return out
	var keys: Array = _pending.keys()
	keys.sort()
	for f: int in keys:
		if f > confirmed:
			break
		var events: Array[Dictionary] = _pending[f]
		_pending.erase(f)
		if f >= _room_from and not events.is_empty():
			out.append({"frame": f, "new": false, "applied": [], "stepped": false, "events": events,
					"late": maxi(0, _newest - f)})
	return out


## Прибирає пам'ять подій старших кадрів: дедуп потрібен лише в межах LATE_EFFECT_FRAMES (старші не показуються
## однаково), черга — у межах PENDING_KEEP_FRAMES і кімнати.
func _prune() -> void:
	if _newest < 0:
		return
	var lo := _newest - LATE_EFFECT_FRAMES
	if _seen.is_empty():
		_seen_lo = maxi(_seen_lo, lo)
	while _seen_lo < lo:
		_seen.erase(_seen_lo)
		_seen_lo += 1
	if _pending.is_empty():
		return
	var keys: Array = _pending.keys()
	for f: int in keys:
		if f < _room_from or f < _newest - PENDING_KEEP_FRAMES:
			_pending.erase(f)


## Ключ події без кадру й порядкового номера: тип, герой і поля, що розрізняють однотипні події.
static func _key(e: Dictionary) -> String:
	var parts: Array[String] = [String(e.type), str(e.get("id", -1))]
	for k in KEY_FIELDS:
		var v: Variant = e.get(k, -1)
		var t := typeof(v)
		parts.append(str(v) if t == TYPE_INT or t == TYPE_BOOL or t == TYPE_STRING or t == TYPE_ARRAY else "~")
	return "|".join(parts)
