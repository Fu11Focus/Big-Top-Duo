class_name CommandTracker
extends RefCounted
## Свої й чужі команди сесії на цьому ПК (крок 8 P6, ADR-0014): без вузлів, часу й вводу — тестується напряму
## (tests/test_net_commands.gd). main.gd повідомляє, що поставив у чергу (on_queued) і що GameFlow застосував
## на кадрі (on_applied), а у відповідь отримує, що показати гравцю (тости про дії напарника) і коли закрити меню.
##
## Меню паузи — локальний UI: відкрите лише в того, хто його відкрив. Пауза — у GameFlow (однакова на обох ПК).
## Меню закривається само, коли гра вже не на паузі (продовжив напарник), а своїх PAUSE у дорозі немає: онлайн
## своя PAUSE летить input_delay кадрів, і весь цей час відкрите меню при «не на паузі» — нормальний стан.

enum Notice { PARTNER_PAUSED, PARTNER_RESUMED, PARTNER_RESTARTED, PARTNER_SELECTED_ROOM, OWN_RESUMED }

## Слот, від імені якого цей ПК дає команди (онлайн — свій герой у Lockstep; локально — LocalFrameSource.LOCAL_SLOT,
## і тоді всі команди «свої»).
var my_slot := 0
## Скільки своїх PAUSE поставлено в чергу, але ще не застосовано на кадрі.
var own_pause_in_flight := 0
## Меню закрито через RESUME напарника: коли меню перестане тримати гру, свою RESUME не надсилати (гра вже йде,
## а напарник за цей час міг знову поставити паузу — наша RESUME зняла б її).
var suppress_resume := false


func reset(slot: int) -> void:
	my_slot = slot
	own_pause_in_flight = 0
	suppress_resume = false


## Команду з цього ПК поставлено в чергу джерела кадрів.
func on_queued(cmd: int) -> void:
	if cmd == NetProtocol.Cmd.PAUSE:
		own_pause_in_flight += 1


## Свої меню відкрили: наступна RESUME при закритті — справжня.
func on_menu_opened() -> void:
	suppress_resume = false


## Меню перестало тримати гру: чи надсилати RESUME (false — меню закрила RESUME напарника).
func take_resume() -> bool:
	if suppress_resume:
		suppress_resume = false
		return false
	return true


## Команди, застосовані на кадрі (GameFlow.step_frame → "applied"). menu_open — чи відкрите своє меню до цього кадру.
## Повертає, що показати: [{"notice": Notice, "room": номер кімнати для PARTNER_SELECTED_ROOM}].
## PAUSE напарника при відкритому своєму меню тосту не дає (обидва відкрили меню майже одночасно).
func on_applied(applied: Array, menu_open: bool) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in applied:
		var cmd := int(c.cmd)
		var changed: bool = c.changed
		if int(c.slot) == my_slot:
			if cmd == NetProtocol.Cmd.PAUSE:
				own_pause_in_flight = maxi(0, own_pause_in_flight - 1)
			elif cmd == NetProtocol.Cmd.RESUME and changed:
				out.append({"notice": Notice.OWN_RESUMED})
			continue
		if not changed:
			continue
		match cmd:
			NetProtocol.Cmd.PAUSE:
				if not menu_open:
					out.append({"notice": Notice.PARTNER_PAUSED})
			NetProtocol.Cmd.RESUME:
				out.append({"notice": Notice.PARTNER_RESUMED})
			NetProtocol.Cmd.RESTART:
				out.append({"notice": Notice.PARTNER_RESTARTED})
			NetProtocol.Cmd.SELECT_ROOM:
				out.append({"notice": Notice.PARTNER_SELECTED_ROOM, "room": int(c.arg)})
	return out


## Після кадру: чи закрити своє відкрите меню, бо гра вже не на паузі, а своїх PAUSE у дорозі немає. true —
## main.gd закриває меню, а RESUME при його закритті не надсилається (take_resume).
func should_close_menu(menu_open: bool, paused: bool) -> bool:
	if menu_open and not paused and own_pause_in_flight == 0:
		suppress_resume = true
		return true
	return false
