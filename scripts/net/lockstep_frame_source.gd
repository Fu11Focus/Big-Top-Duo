class_name LockstepFrameSource
extends FrameSource
## Мережеве джерело кадрів (крок 7 P6, ADR-0014): кадри з Lockstep сесії. Щотіку бере ввід свого героя
## (input_provider), планує його в Lockstep на кадр F + input_delay разом з однією командою сесії з черги, шле пакет
## INPUT напарнику й повертає кадр, лише коли є ввід обох героїв (Lockstep.can_advance), інакше null — гра чекає.
## Тіки, на яких Lockstep свого вводу не чекає (сон, зупинка), ввід однаково опитується й накопичується в latch
## (InputLatch): короткий тап за цей час потрапляє в наступний кадр вводу, а не губиться.
##
## Команди сесії (пауза, перезапуск, вибір кімнати) їдуть у кадрі вводу: застосовуються на кадрі F + delay на обох ПК.
## В один кадр — одна команда; решта чекають наступних кадрів у порядку черги.
##
## Після кроку гри (on_frame_applied) хеш стану (GameFlow.state_hash) іде в Lockstep для звірки з напарником. При
## розбіжності — desynced: кадрів більше немає, гра стоїть (дамп і відтворення — крок 9).
##
## Пакети від напарника приймає NetSession.update() (до next_frame() того самого тіку).
##
## Вирівнювання годинників (крок 10, FrameSync за схемою GGPO): щотіку своя перевага кадрів
## (Lockstep.local_frame_advantage за середнім RTT сесії) іде в NetSession — та шле її напарнику в PING; на кожен свій
## кадр вводу пара (своя, напарника) іде в sync. Коли sync рекомендує сон на N кадрів, N тіків поспіль не ступаємо
## (як GGPO-застосунок спить N кадрів на GGPO_EVENTCODE_TIMESYNC); рендер живе, інтерполяцію тримає
## WorldView.hold_interpolation. Це лише КОЛИ, а не ЩО: ввід і команди кадру ті самі, детермінізм цілий. Тіки без кадру
## (stall) і сну (sleep) пишемо в історію на STATS_WINDOW_TICKS для налагоджувального HUD. Зупинки йдуть і в sync
## (note_stall): після довгої (мережевий сплеск) він деякий час сну не рекомендує.

## Розсинхрон виявлено на кадрі frame.
signal desync(frame: int)

## Що сталося в тіку (історія для HUD).
enum Tick { STEP, STALL, SLEEP }

## Скільки останніх тіків тримаємо для статистики зупинок у HUD (10 с).
const STATS_WINDOW_TICKS := 600
## Скільки тіків поспіль без кадру, щоб показати «Чекаємо напарника…» (1 с): коротші зупинки — просто гикання.
const WAIT_NOTICE_TICKS := 60

var session: NetSession
var lock: Lockstep
## Callable без аргументів → словник вводу свого героя.
var input_provider: Callable
var desynced := false
## Тіки без кадру поспіль і всього (для налагоджувального рядка).
var stall_ticks := 0
var total_stalls := 0
## Вирівнювання годинників (вимикається для порівняння в тестах).
var sync := FrameSync.new()
var align_enabled := true
## Скільки тіків сну ще лишилось з останньої рекомендації FrameSync, і скільки тіків проспано всього.
var sleep_left := 0
var total_sleep_ticks := 0
## Історія тіків (Tick) — кільце на STATS_WINDOW_TICKS, і скільки тіків усього.
var _history := PackedByteArray()
var _ticks := 0
## Натискання кнопок між кадрами вводу (тіки сну й зупинок).
var latch := InputLatch.new()
var _pending: Array[Dictionary] = []
var _last_frame := -1


func _init(session_value: NetSession, provider: Callable) -> void:
	session = session_value
	lock = session.lockstep
	input_provider = provider
	lock.desync_detected.connect(_on_desync)
	_history.resize(STATS_WINDOW_TICKS)


func queue_command(cmd: int, arg: int = 0) -> void:
	if cmd == NetProtocol.Cmd.NONE:
		return
	_pending.append({"cmd": cmd, "arg": arg})


## Скільки команд ще чекають свого кадру.
func pending_count() -> int:
	return _pending.size()


func next_frame() -> Variant:
	if desynced:
		return null
	# Своя перевага кадрів щотіку (GGPO SetLocalFrameNumber у кожному DoPoll); до першого заміру RTT — 0
	var advantage := lock.local_frame_advantage(session.rtt_avg_ms) if session.rtt_avg_ms >= 0.0 else 0
	session.local_frame_advantage = advantage
	# Ввід опитуємо щотіку: між кадрами вводу натискання накопичуються, щоб тап під час сну чи зупинки не загубився
	var inp: Dictionary = input_provider.call()
	if not lock.wants_local_input():
		latch.hold(inp)
	else:
		var c: Dictionary = _pending.pop_front() if not _pending.is_empty() else {"cmd": NetProtocol.Cmd.NONE, "arg": 0}
		var f := lock.push_local(latch.take(inp), int(c.cmd), int(c.arg))
		# Замір у вікно — на кожен свій кадр вводу (GGPO TimeSync::advance_frame у SendInput)
		sync.advance_frame(f, advantage, session.remote_frame_advantage)
	session.send_input(lock.make_input_packet())
	if align_enabled and sleep_left == 0:
		sleep_left = sync.poll(lock.current_frame)
	if sleep_left > 0:
		sleep_left -= 1
		total_sleep_ticks += 1
		_record(Tick.SLEEP)
		return null
	if not lock.can_advance():
		stall_ticks += 1
		total_stalls += 1
		sync.note_stall(lock.current_frame, stall_ticks)
		_record(Tick.STALL)
		return null
	stall_ticks = 0
	_record(Tick.STEP)
	var fr := lock.advance()
	_last_frame = int(fr.frame)
	return {"inputs": fr.inputs, "commands": fr.commands}


func on_frame_applied(flow: GameFlow) -> void:
	if _last_frame >= 0 and lock.wants_hash(_last_frame):
		lock.record_hash(_last_frame, flow.state_hash())


## Номер останнього ступленого кадру сесії (−1 — ще жодного).
func last_frame() -> int:
	return _last_frame


## Гра стоїть через напарника вже помітно довго: від нього тиша NetSession.WAIT_NOTICE_USEC або немає кадру
## WAIT_NOTICE_TICKS тіків поспіль. Після розсинхрону — ні (там свій напис).
func waiting_for_partner() -> bool:
	if desynced:
		return false
	return stall_ticks >= WAIT_NOTICE_TICKS or session.silence_usec() >= NetSession.WAIT_NOTICE_USEC


## Статистика за останні STATS_WINDOW_TICKS тіків: {ticks — скільки тіків у вікні, stalls — скільки зупинок (серій
## тіків без кадру поспіль), stall_ticks — тіків у зупинках, longest — найдовша зупинка в тіках, sleeps — снів
## вирівнювання (серій тіків сну), sleep_ticks — тіків сну}.
func stats() -> Dictionary:
	var n := mini(_ticks, STATS_WINDOW_TICKS)
	var out := {"ticks": n, "stalls": 0, "stall_ticks": 0, "longest": 0, "sleeps": 0, "sleep_ticks": 0}
	var prev: int = Tick.STEP
	var run := 0
	for i in n:
		var t: int = _history[(_ticks - n + i) % STATS_WINDOW_TICKS]
		if t == Tick.STALL:
			if prev != Tick.STALL:
				out.stalls += 1
				run = 0
			run += 1
			out.stall_ticks += 1
			out.longest = maxi(int(out.longest), run)
		elif t == Tick.SLEEP:
			if prev != Tick.SLEEP:
				out.sleeps += 1
			out.sleep_ticks += 1
		prev = t
	return out


func _record(t: Tick) -> void:
	_history[_ticks % STATS_WINDOW_TICKS] = t
	_ticks += 1


func _on_desync(frame: int) -> void:
	desynced = true
	desync.emit(frame)
