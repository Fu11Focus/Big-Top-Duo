class_name RollbackFrameSource
extends FrameSource
## Мережеве джерело кадрів rollback (P7 крок 5, ADR-0015): кадри з RollbackNet сесії. Роль — як у LockstepFrameSource
## для P6, але гра не чекає вводу напарника: його передбачає RollbackSession, а коли справжній ввід розходиться з
## передбаченим, за один тік відбувається відкат, повтор кадрів і новий кадр — усе в step(), до рендера.
##
## Тік (step):
## 1. Своя перевага кадрів (RollbackNet.local_frame_advantage за середнім RTT сесії) — у NetSession (піде напарнику в
##    PING) і, на кожен свій кадр вводу, разом із перевагою напарника — у FrameSync (вирівнювання годинників GGPO).
## 2. Ввід свого героя (input_provider) опитується щотіку. Якщо сесія чекає свого вводу — він (разом з натисканнями,
##    накопиченими в InputLatch за тіки без зразка) і ОДНА команда сесії з черги йдуть у RollbackNet.push_local на
##    кадр current_frame + input_delay; інакше натискання накопичуються в latch, щоб короткий тап не загубився.
## 3. Якщо FrameSync рекомендує сон на N кадрів — пропускаємо N тіків (лише шлемо пакет), але не поспіль, а по одному
##    раз на SLEEP_SPACING_TICKS тіків: гра не завмирає блоком, а ледь помітно сповільнюється (як bevy_ggrs, що
##    розтягує кадр, поки session.frames_ahead() > 0). Зупинка на ліміті передбачення за цей час теж рахується як
##    пропущений тік: вона так само відкидає нас назад на кадр.
## 4. RollbackNet.advance(): відкат і повтор, якщо треба, і новий кадр (або «стоп» на ліміті передбачення); звірка
##    хешів підтверджених кадрів — усередині RollbackNet. Записи симульованих кадрів (RollbackSession.take_effects) —
##    результат step(); що з них показувати — вирішує FramePresenter (дедуп повторів, важливі події — лише після
##    підтвердження кадру, confirmed_frame()).
## 5. Пакет INPUT напарнику — після advance(), щоб ack і хеш підтвердженого кадру були найсвіжіші.
##
## Команди сесії (пауза, перезапуск, вибір кімнати) їдуть у кадрі вводу й застосовуються на кадрі
## F + command_lead обох ПК (RollbackSession): лише на підтверджених кадрах, у повторі — ті самі.
##
## Помилка сесії (розсинхрон, порушення інваріанту) обробляє NetSession (BYE(DESYNC), кінець сесії); після неї
## RollbackNet кадрів не дає, step() повертає порожньо. Якщо помилку виявлено всередині advance() цього тіку (звірка
## своїх нових хешів), записи цього тіку теж не повертаються: сесія вже скінчилась, гра в локальному режимі, і
## показувати кадри мертвої сесії (тости дій напарника поверх повідомлення про розсинхрон) не можна.
##
## Пакети від напарника приймає NetSession.update() (до step() того самого тіку).

## Що сталося в тіку (історія для HUD).
## SLEEP_FIRST — перший пропущений тік рекомендації FrameSync, SLEEP — решта її тіків (сон розтягнутий, тож серії
## тіків сну поспіль уже не відповідають рекомендаціям).
enum Tick { STEP, STALL, SLEEP, SLEEP_FIRST }

## Скільки останніх тіків тримаємо для статистики зупинок у HUD (10 с).
const STATS_WINDOW_TICKS := 600
## Вирівнювання годинників: пропускаємо один тік раз на стільки тіків (≈ −12% швидкості гри на час вирівнювання), а
## не кілька поспіль: один пропущений тік гравець майже не бачить, а блок із 2–9 — це завмирання на 33–150 мс.
const SLEEP_SPACING_TICKS := 8

var session: NetSession
var net: RollbackNet
## Callable без аргументів → словник вводу свого героя.
var input_provider: Callable
## Вирівнювання годинників (вимикається для порівняння в тестах).
var sync := FrameSync.new()
var align_enabled := true
## Скільки тіків сну ще лишилось з останньої рекомендації FrameSync, і скільки тіків проспано всього.
var sleep_left := 0
var total_sleep_ticks := 0
## Раз на скільки тіків пропускаємо тік під час вирівнювання (1 — поспіль, блоком; тест порівнює з поведінкою P6).
var sleep_spacing := SLEEP_SPACING_TICKS
## Скільки тіків ще чекати до наступного пропуску (розтягнутий сон).
var _sleep_wait := 0
## Наступний пропущений тік — перший у своїй рекомендації (для статистики HUD).
var _sleep_first := false
## Тіки без кадру (ліміт передбачення) поспіль і всього.
var stall_ticks := 0
var total_stalls := 0
## Натискання кнопок між кадрами вводу (тіки сну й зупинок).
var latch := InputLatch.new()
## Історія тіків (Tick) — кільце на STATS_WINDOW_TICKS, і скільки тіків усього.
var _history := PackedByteArray()
var _ticks := 0
var _pending: Array[Dictionary] = []
## Номер останнього нового (не повтору) симульованого кадру.
var _last_frame := -1


func _init(session_value: NetSession, provider: Callable) -> void:
	session = session_value
	net = session.rollback
	input_provider = provider
	_history.resize(STATS_WINDOW_TICKS)
	sync.configure_rollback()


func queue_command(cmd: int, arg: int = 0) -> void:
	if cmd == NetProtocol.Cmd.NONE:
		return
	_pending.append({"cmd": cmd, "arg": arg})


## Скільки команд ще чекають свого кадру.
func pending_count() -> int:
	return _pending.size()


## Rollback не дає кадрів по одному: увесь тік — у step().
func next_frame() -> Variant:
	return null


func step(_flow: GameFlow) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not net.is_running():
		return out
	# Своя перевага кадрів щотіку (GGPO SetLocalFrameNumber у кожному DoPoll); до першого заміру RTT — 0
	var advantage := net.local_frame_advantage(session.rtt_avg_ms) if session.rtt_avg_ms >= 0.0 else 0
	session.local_frame_advantage = advantage
	# Ввід опитуємо щотіку: між кадрами вводу натискання накопичуються, щоб тап під час сну чи зупинки не загубився
	var inp: Dictionary = input_provider.call()
	if not net.wants_local_input():
		latch.hold(inp)
	else:
		var c: Dictionary = _pending.pop_front() if not _pending.is_empty() else {"cmd": NetProtocol.Cmd.NONE, "arg": 0}
		var f := net.push_local(latch.take(inp), int(c.cmd), int(c.arg))
		# Замір у вікно — на кожен свій кадр вводу (GGPO TimeSync::advance_frame у SendInput)
		if f >= 0:
			sync.advance_frame(f, advantage, session.remote_frame_advantage)
	if align_enabled and sleep_left == 0:
		sleep_left = sync.poll(net.session.current_frame)
		_sleep_wait = 0
		_sleep_first = sleep_left > 0
	if sleep_left > 0:
		if _sleep_wait > 0:
			_sleep_wait -= 1
		else:
			sleep_left -= 1
			_sleep_wait = maxi(sleep_spacing, 1) - 1
			total_sleep_ticks += 1
			_record(Tick.SLEEP_FIRST if _sleep_first else Tick.SLEEP)
			_sleep_first = false
			session.send_input(net.make_input_packet())
			return out
	var ok := net.advance()
	if net.session != null:
		out = net.session.take_effects()
	if not net.is_running():
		out.clear()
	if ok:
		stall_ticks = 0
		_record(Tick.STEP)
		_last_frame = net.session.current_frame - 1
	else:
		stall_ticks += 1
		total_stalls += 1
		# Зупинка вже відкинула нас на кадр назад — стільки ж із рекомендованого сну знімаємо
		if sleep_left > 0:
			sleep_left -= 1
		if net.session != null:
			sync.note_stall(net.session.current_frame, stall_ticks)
		_record(Tick.STALL)
	session.send_input(net.make_input_packet())
	return out


## Підтверджений кадр сесії після останнього step() (RollbackSession.confirmed_frame); −1 — сесії вже немає.
func confirmed_frame() -> int:
	if not net.is_running() or net.session == null:
		return -1
	return net.session.confirmed_frame()


## Номер останнього нового симульованого кадру сесії (−1 — ще жодного).
func last_frame() -> int:
	return _last_frame


## Гра стоїть через напарника вже помітно довго (RollbackNet.waiting_for_partner).
func waiting_for_partner() -> bool:
	return net.waiting_for_partner(session.silence_usec())


## Скільки секунд гра вже стоїть через напарника (для напису «Чекаємо напарника…»).
func waiting_seconds() -> float:
	return maxf(net.stall_ticks * Sim.STEP, session.silence_usec() / 1.0e6)


## Статистика за останні STATS_WINDOW_TICKS тіків, формат LockstepFrameSource.stats(): {ticks, stalls — серій тіків
## без кадру, stall_ticks, longest — найдовша зупинка в тіках, sleeps — снів вирівнювання (рекомендацій FrameSync, що
## почались у вікні; їхні тіки розтягнуті в часі), sleep_ticks — пропущених тіків}.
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
		elif t == Tick.SLEEP or t == Tick.SLEEP_FIRST:
			if t == Tick.SLEEP_FIRST:
				out.sleeps += 1
			out.sleep_ticks += 1
		prev = t
	return out


func _record(t: Tick) -> void:
	_history[_ticks % STATS_WINDOW_TICKS] = t
	_ticks += 1
