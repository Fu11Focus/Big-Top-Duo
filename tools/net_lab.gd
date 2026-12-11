extends SceneTree
## Лабораторія rollback-онлайну з командного рядка (P7 кроки 7–8): друкує цифри HUD мережі (відставання підтвердженого
## кадру, зупинки за 10 с, сни вирівнювання, відкати, стрибки героя напарника) для заданої мережі й годинників.
## Не тест (не входить у tools/test.sh): для підбору параметрів і порівняння «до / після». Модель і параметри —
## tests/rollback_lab.gd.
##
## Змодельований час (детерміновано, секунди):
##   godot --headless --path . --script res://tools/net_lab.gd -- lag=59 jitter=22 loss=0.02 [ключ=значення …]
## Профіль плейтесту 2026-12-10 (RTT ≈ 117 ± 22 мс зі сплесками до 300 мс):
##   … -- lag=50 jitter=15 loss=0.02 spike=300 spike_min=40 gap_min=150 gap_max=700
## Справжній час і ENet (два процеси на 127.0.0.1, LagTransport як у грі з --lag; fps=20 — повільний рендер цього ПК):
##   … net_lab.gd -- real=host lag=59 jitter=22 loss=0.02   і   … net_lab.gd -- real=join lag=59 jitter=22 loss=0.02

const Lab := preload("res://tests/rollback_lab.gd")

## Порт режиму справжнього часу.
const REAL_PORT := 7791
## Скільки чекати з'єднання в режимі справжнього часу, мкс.
const REAL_CONNECT_USEC := 30_000_000

var cfg := Lab.DEFAULTS.duplicate()
## Режим справжнього часу ("host" / "join"; "" — змодельований час) і його стан.
var _real := ""
var _fps := 0
var _peer: Lab.Peer
var _began := 0
var _play_start := -1


func _init() -> void:
	var title: PackedStringArray = []
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=")
		if kv.size() != 2:
			continue
		title.append(a)
		if kv[0] == "real":
			_real = kv[1]
		elif kv[0] == "fps":
			_fps = kv[1].to_int()
		elif cfg.has(kv[0]):
			cfg[kv[0]] = kv[1].to_float()
	if _real == "":
		for line in Lab.report(Lab.run(cfg), " ".join(title)):
			print(line)
		quit(0)
	else:
		_start_real()


func _start_real() -> void:
	var host := _real == "host"
	var inner: NetTransport = ENetTransport.create_host(REAL_PORT) if host \
			else ENetTransport.create_client("127.0.0.1", REAL_PORT)
	var transport := LagTransport.new(inner, cfg.lag, cfg.jitter, cfg.loss)
	var delay := int(cfg.delay) if int(cfg.delay) > 0 else NetSession.AUTO_INPUT_DELAY
	var s := NetSession.new(transport, host, Lab.GODOT, Lab.DATA, int(cfg.room), delay)
	s.use_rollback = host
	if int(cfg.pred) > 0:
		s.rollback_max_prediction = int(cfg.pred)
	var p := Lab.Peer.new()
	p.name = _real
	p.session = s
	p.gen = Lab.ScriptedInput.new(int(cfg.seed) * 31 + (0 if host else 1))
	p.lag_hist.resize(32)
	s.started.connect(Lab._on_started.bind(p, RoomSequence.build(RoomPool.new()), int(cfg.align) != 0,
			int(cfg.legacy) != 0))
	_peer = p
	if _fps > 0:
		Engine.max_fps = _fps
	_began = Time.get_ticks_usec()
	s.start(_began)


func _physics_process(_delta: float) -> bool:
	if _real == "":
		return false
	var s := _peer.session
	var now := Time.get_ticks_usec()
	if s.state == NetSession.State.ROLES and not s.my_locked() and not s.lock_pending:
		if not s.is_host:
			s.set_role_cursor(Sim.HEAVY)
			s.confirm_role()
		elif s.partner_locked():
			s.set_role_cursor(Sim.LIGHT)
			s.confirm_role()
	if _play_start < 0 and s.is_playing():
		_play_start = now
	Lab._tick(_peer, [], now, _play_start >= 0 and now - _play_start >= Lab.WARMUP_USEC)
	var done := _play_start >= 0 and now - _play_start >= roundi(float(cfg.seconds) * 1.0e6) + Lab.WARMUP_USEC
	if done or s.state == NetSession.State.ENDED or (_play_start < 0 and now - _began > REAL_CONNECT_USEC):
		var r := {"ok": done, "peers": [_peer.metrics()], "rtt": s.rtt_avg_ms, "rtt_jitter": s.jitter_ms,
				"delay": s.input_delay, "pred": s.max_prediction, "ended": [s.end_reason]}
		for line in Lab.report(r, "real=%s fps=%d" % [_real, _fps]):
			print(line)
		if s.state != NetSession.State.ENDED:
			s.close()
		for c: Dictionary in s.started.get_connections():
			s.started.disconnect(c.callable)
		_peer.source = null
		_peer.session = null
		_real = ""
		quit(0)
	return false
