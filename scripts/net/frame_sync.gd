class_name FrameSync
extends RefCounted
## Вирівнювання годинників двох ПК (крок 10 P6) за схемою GGPO time sync (github.com/pond3r/ggpo, MIT):
## src/lib/ggpo/timesync.cpp, network/udp_proto.cpp, backends/p2p.cpp. Чиста логіка: без вузлів і без часу рушія —
## переваги кадрів подає власник (LockstepFrameSource), номер кадру — Lockstep.
##
## Перевага кадрів (frame advantage) у GGPO — на скільки кадрів МИ ПОЗАДУ напарника (знак «навпаки», udp_proto.cpp:
## SetLocalFrameNumber): local = кадр_напарника_за_оцінкою − свій_кадр. Додатна — ми відстаємо, від'ємна — ми попереду.
## Кожен ПК рахує свою local і шле напарнику (у нас — у PING, як GGPO у quality report); отримане від напарника —
## remote. Якщо ми попереду на d кадрів: local ≈ −d, remote ≈ +d (сталі зсуви оцінки однакові в обох і скорочуються).
##
## Алгоритм (timesync.cpp, дослівно):
## - advance_frame: на кожен свій кадр вводу пам'ятаємо local і remote у кільцях на FRAME_WINDOW_SIZE (індекс —
##   номер кадру за модулем; на старті кільця заповнені нулями, як memset у GGPO).
## - recommend_frame_wait_duration: середнє кожного кільця; якщо local_avg >= remote_avg — 0 (ми не попереду, або
##   ПК не згодні, хто попереду); інакше sleep = int((remote_avg − local_avg) / 2 + 0,5) — половина різниці, бо
##   напарник за той самий час «наздоганяє» другу половину; менше MIN_FRAME_ADVANTAGE — 0; більше MAX — MAX.
## - Опитування (p2p.cpp DoPoll): коли current_frame > next_recommended_sleep, питаємо рекомендацію; якщо вона > 0 —
##   віддаємо її грі й наступну даємо не раніше ніж через RECOMMENDATION_INTERVAL кадрів. Якщо 0 — питаємо знову на
##   наступному кадрі.
## - Застосування (vectorwar.cpp, GGPO_EVENTCODE_TIMESYNC): гра «спить» frames_ahead кадрів поспіль. У нас — стільки
##   тіків без кроку Sim (LockstepFrameSource), рендер і інтерполяція живуть далі.
## require_idle_input у p2p завжди false (udp_proto.cpp RecommendFrameDelay), тож перевірку «ввід не змінювався» не
## переносимо.
##
## Адаптація під lockstep (у GGPO — rollback): MIN_FRAME_ADVANTAGE 2 замість 3 і RECOMMENDATION_INTERVAL 60 замість 240,
## пояснення — біля констант. Усе інше — як у GGPO.
##
## Тиша після довгої зупинки (нашого немає в GGPO; fix/time-sync-jitter, плейтест через реле Tailscale 2026-12-09):
## зупинка від LONG_STALL_TICKS тіків — це мережевий сплеск (реле поверх TCP, head-of-line), а не різниця годинників.
## Вона сама вже синхронізує ПК (обидва чекають), а вікна переваг після неї забиті шумом: свої заміри з моменту, коли
## пакети напарника перестали приходити, і застарілі звіти напарника з його сплеску. GGPO оцінку не фільтрує (і GGRS
## теж: останній RTT, середнє по вікну 30), бо в rollback хибна рекомендація майже нічого не коштує, а в lockstep кожен
## сон — це завмирання. Тож QUIET_AFTER_STALL_FRAMES кадрів після довгої зупинки сну не рекомендуємо (note_stall).
## Різницю годинників це не зачіпає: від неї зупинки по 1–2 тіки.
##
## Rollback (P7 крок 8, RollbackFrameSource): там хибний сон майже нічого не коштує, зате кожен кадр переваги з'їдає
## вікно передбачення, тож параметри інші — ROLLBACK_* нижче (configure_rollback): поріг 1 кадр із відкиданням
## дробової частини, як у GGRS (github.com/gschup/ggrs, time_sync.rs: average_frame_advantage), без тиші після зупинок
## (як у GGPO й GGRS), з підтвердженням переваги двома вікнами поспіль (ROLLBACK_CONFIRM_FRAMES — наше, проти хибних
## снів на сплесках мережі). Сам сон RollbackFrameSource розтягує по одному тіку (а не блоком), як bevy_ggrs.
##
## Детермінізм: FrameSync впливає лише на те, КОЛИ ПК ступає кадр, а не на те, що в ньому.

## Скільки останніх кадрів усереднюємо переваги (GGPO FRAME_WINDOW_SIZE = 40, timesync.h:14): ≈0,67 с гри, згладжує
## розкид RTT і рідкі звіти напарника.
const FRAME_WINDOW_SIZE := 40
## Менший «сон» не рекомендуємо, кадрів: сон починається, коли ми попереду в середньому на 1,5 кадру й більше.
## GGPO MIN_FRAME_ADVANTAGE = 3 (timesync.h:16). Адаптовано до 2: у rollback бути попереду на 1–2 кадри майже нічого не
## коштує (кілька кадрів перерахунку), а в lockstep кожен кадр переваги з'їдає запас на розкид мережі
## (input_delay − RTT/2 ≈ 2–3 кадри): той, хто попереду на 2,5 кадру, уже стоїть на межі й ловить зупинку від кожного
## запізнілого пакета, тож поріг GGPO 3 (перевага ≥ 2,5) у нас не спрацьовує ніколи (tests/test_net_sync.gd: жодного
## сну навіть за різниці годинників 3%). 1 — замало: оцінка переваги цілочисельна, звіт напарника приходить раз на
## 250 мс, і шум у ±1 кадр давав хибні сни в обидва боки (гойдання: хто поспав, той потім «позаду», і спить напарник).
const MIN_FRAME_ADVANTAGE := 2
## Більший «сон» за раз не рекомендуємо, кадрів (GGPO MAX_FRAME_ADVANTAGE = 9, timesync.h:17): ≈150 мс завмирання
## максимум. У lockstep більше ніж на input_delay + 1 кадр ніхто й не забіжить.
const MAX_FRAME_ADVANTAGE := 9
## Після рекомендованого сну наступна — не раніше ніж через стільки кадрів (1 с). GGPO RECOMMENDATION_INTERVAL = 240
## (p2p.cpp:10, 4 с). Адаптовано до 60: у rollback між снами годинник може «відпливти» на кілька кадрів без жодної
## зупинки (вікно передбачення — RollbackSession.MAX_PREDICTION кадрів), а в lockstep запас лише ≈ input_delay − RTT/2 кадрів: що далі між снами
## відпливає швидший ПК, то більше він стоїть на межі зупинками. За звичайних годинників (розбіжність у мільйонних)
## різниці між 60 і 240 немає; за різниці частот 3% з інтервалом 240 зупинок майже стільки ж, як без вирівнювання.
## Інваріант GGPO зберігається: інтервал більший за вікно (40), тож кожна рекомендація бачить наслідки попереднього сну.
const RECOMMENDATION_INTERVAL := 60

## Зупинка від стількох тіків поспіль (100 мс) — мережевий сплеск, а не годинник: швидший годинник упирається в межу
## lockstep по одному кадру (зупинки 1–2 тіки), загублений пакет перекриває наступний (кадри в пакеті повторюються).
const LONG_STALL_TICKS := 6
## Скільки кадрів після довгої зупинки не рекомендуємо сон (2 с): вікно FRAME_WINDOW_SIZE (40) має заповнитись свіжими
## замірами, а звіт напарника — прийти вже після його сплеску (PING раз на 15 кадрів + доставка зі сплеском до ≈0,5 с),
## разом ≈ 85–100 кадрів, з запасом. Коротша тиша (100) пропускала хибні сни на реле (tests/test_net_sync.gd).
const QUIET_AFTER_STALL_FRAMES := 120

## Rollback: гальмуємо, щойно ми попереду в середньому на цілий кадр (GGRS рахує int((remote − local) / 2) і в
## bevy_ggrs сповільнює гру за будь-якого значення > 0). Перевага з'їдає вікно передбачення того, хто попереду: він
## раніше впирається в ліміт і зупиняється.
const ROLLBACK_MIN_FRAME_ADVANTAGE := 1
## Rollback: наступна рекомендація — не раніше ніж через стільки кадрів (1 с, як RECOMMENDATION_INTERVAL у GGRS):
## вікно (40 кадрів) і звіт напарника (PING раз на 15 кадрів + дорога) мають побачити наслідки попереднього сну.
const ROLLBACK_RECOMMENDATION_INTERVAL := 60

## Rollback: рекомендація видається, лише якщо перевага тримається стільки кадрів поспіль (два вікна, ≈1,3 с). Сплеск
## затримки мережі на кілька кадрів занижує свою оцінку (кадр напарника застарів — «ми попереду») і за поріг в 1 кадр
## давав хибний сон, після якого «попереду» опинявся напарник і спав уже він: у профілі плейтесту (tools/net_lab.gd,
## сплески до 300 мс) обидва ПК пропускали по ≈30–37 тіків за хвилину. Сплеск минає швидше, ніж за два вікна, а різниця
## годинників — ні; з підтвердженням там само 2–5 тіків. Ціна: справжню перевагу знімаємо на ≈1,3 с пізніше (при
## різниці частот 1% швидший ПК тримається попереду на ≈1,6 кадру замість ≈0,8). Медіана по вікну замість
## середнього не допомогла: сплеск до 12 кадрів займає чималу частку вікна з 40.
const ROLLBACK_CONFIRM_FRAMES := 2 * FRAME_WINDOW_SIZE

## Параметри алгоритму (за замовчуванням — константи вище; тест підміняє їх, щоб порівняти з оригінальними GGPO).
var min_frame_advantage := MIN_FRAME_ADVANTAGE
var max_frame_advantage := MAX_FRAME_ADVANTAGE
var recommendation_interval := RECOMMENDATION_INTERVAL
## 0 — тиша після довгої зупинки вимкнена (тест порівнює з поведінкою до виправлення).
var long_stall_ticks := LONG_STALL_TICKS
var quiet_after_stall_frames := QUIET_AFTER_STALL_FRAMES
## Округлення половини різниці: true — до найближчого (GGPO: int(x + 0,5)), false — відкинути дробову частину (GGRS).
var round_half_up := true
## Скільки кадрів поспіль рекомендація має лишатись ненульовою, перш ніж її видати (0 — одразу, як у GGPO).
var confirm_frames := 0

## Остання ненульова рекомендація сну (кадрів) і кадр, на якому її дано (−1 — ще не було); для HUD.
var last_recommendation := 0
var last_recommendation_frame := -1
## Скільки разів рекомендували сон і скільки кадрів усього (для HUD і тестів).
var recommendations := 0
var recommended_frames := 0

## Кільця local і remote переваг за номером кадру (GGPO _local, _remote).
var _local := PackedInt32Array()
var _remote := PackedInt32Array()
## Наступна рекомендація — лише коли current_frame більший за це (GGPO _next_recommended_sleep).
var _next_recommended_sleep := 0
## Кадр, з якого рекомендація безперервно ненульова (−1 — зараз нульова); для confirm_frames.
var _pending_since := -1
## Кадр, на якому була остання довга зупинка (нема — далеко в минулому).
var _last_long_stall_frame := -(1 << 30)


func _init() -> void:
	_local.resize(FRAME_WINDOW_SIZE)
	_remote.resize(FRAME_WINDOW_SIZE)
	_local.fill(0)
	_remote.fill(0)


## Параметри для rollback (див. опис класу): поріг 1 кадр без округлення вгору, інтервал 60, без тиші після зупинок,
## рекомендація — лише після ROLLBACK_CONFIRM_FRAMES кадрів стійкої переваги.
func configure_rollback() -> void:
	min_frame_advantage = ROLLBACK_MIN_FRAME_ADVANTAGE
	recommendation_interval = ROLLBACK_RECOMMENDATION_INTERVAL
	round_half_up = false
	long_stall_ticks = 0
	confirm_frames = ROLLBACK_CONFIRM_FRAMES


## Замір на свій кадр вводу frame (GGPO TimeSync::advance_frame, викликається з SendInput): своя перевага local і
## остання отримана від напарника remote (кадрів, знак GGPO: додатна — ми позаду).
func advance_frame(frame: int, local_advantage: int, remote_advantage: int) -> void:
	var i := posmod(frame, FRAME_WINDOW_SIZE)
	_local[i] = local_advantage
	_remote[i] = remote_advantage


## Середня своя перевага по вікну (з нулями, поки вікно не заповнилось, як у GGPO).
func local_average() -> float:
	return _average(_local)


## Середня перевага напарника по вікну.
func remote_average() -> float:
	return _average(_remote)


## Скільки кадрів поспати зараз (GGPO TimeSync::recommend_frame_wait_duration без require_idle_input), без інтервалу.
func recommend_frame_wait_duration() -> int:
	var advantage := local_average()
	var radvantage := remote_average()
	# Гальмує лише той, хто попереду, і лише якщо обидва ПК згодні, хто саме
	if advantage >= radvantage:
		return 0
	# Половина різниці: поки ми спимо, напарник ступає й закриває другу половину
	var sleep_frames := int((radvantage - advantage) / 2.0 + (0.5 if round_half_up else 0.0))
	if sleep_frames < min_frame_advantage:
		return 0
	return mini(sleep_frames, max_frame_advantage)


## Тік без кадру (зупинка: немає вводу напарника) на кадрі current_frame, stall_ticks — скільки тіків поспіль. Довга
## зупинка вмикає тишу на quiet_after_stall_frames кадрів.
func note_stall(current_frame: int, stall_ticks: int) -> void:
	if long_stall_ticks > 0 and stall_ticks >= long_stall_ticks:
		_last_long_stall_frame = current_frame


## Чи діє зараз тиша після довгої зупинки (для HUD і тестів).
func is_quiet(current_frame: int) -> bool:
	return long_stall_ticks > 0 and current_frame - _last_long_stall_frame <= quiet_after_stall_frames


## Опитування раз на тік із поточним кадром сесії (GGPO Peer2PeerBackend::DoPoll). Повертає, скільки кадрів поспати
## (0 — не треба або ще не час).
func poll(current_frame: int) -> int:
	if current_frame <= _next_recommended_sleep:
		return 0
	# Після мережевого сплеску вікна переваг брешуть, а зупинка вже синхронізувала ПК
	if is_quiet(current_frame):
		return 0
	var sleep_frames := recommend_frame_wait_duration()
	if sleep_frames <= 0:
		_pending_since = -1
		return 0
	# Перевага має протриматись confirm_frames кадрів поспіль: сплеск мережі за цей час минає, годинник — ні
	if confirm_frames > 0:
		if _pending_since < 0:
			_pending_since = current_frame
		if current_frame - _pending_since < confirm_frames:
			return 0
		_pending_since = -1
	_next_recommended_sleep = current_frame + recommendation_interval
	last_recommendation = sleep_frames
	last_recommendation_frame = current_frame
	recommendations += 1
	recommended_frames += sleep_frames
	return sleep_frames


func _average(ring: PackedInt32Array) -> float:
	var sum := 0
	for v in ring:
		sum += v
	return float(sum) / float(ring.size())

