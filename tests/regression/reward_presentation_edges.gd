extends SceneTree

# Reward presentation regressions for independently reproduced ownership and overlay edges.
const Queue := preload("res://scripts/rewards/reward_presentation_queue.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		print("FAIL: ", label)

func frames(count: int) -> void:
	for _index in range(count):
		await process_frame

func run() -> void:
	var gi: Node = root.get_node("GameInput")
	var gl: Node = root.get_node("GameLocale")
	var ga: Node = root.get_node("GameAudio")
	var gp: Node = root.get_node("GameProgress")
	gi.call("begin_debug_lease")
	gl.call("begin_debug_lease")
	ga.set("debug_persistence_leases", int(ga.get("debug_persistence_leases")) + 1)
	gp.call("begin_debug_lease")
	var queue := Queue.new(7)
	var image := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	var offered := {"key": "chest:7:1:0", "scope": Queue.SCOPE_RUN, "kind": Queue.KIND_CHEST, "epoch": 7,
		"cards": [{"title": "Original", "art": texture}]}
	check(queue.offer(offered) == Queue.OFFER_ACCEPTED, "snapshot offered")
	offered.cards[0].title = "Caller changed"
	check(String(queue.current().cards[0].title) == "Original", "offer isolates nested containers")
	check(queue.current().cards[0].art == texture, "deep snapshot shares Texture2D identity")
	var view := queue.current()
	view.scope = Queue.SCOPE_PERMANENT
	view.cards[0].title = "Reader changed"
	check(StringName(queue.current().scope) == Queue.SCOPE_RUN, "getter cannot change run ownership")
	check(String(queue.current().cards[0].title) == "Original", "getter isolates nested containers")
	var reserved := Queue.new(7)
	var key := "chest:7:2:0"
	reserved.offer({"key": key, "scope": Queue.SCOPE_RUN, "kind": Queue.KIND_CHEST, "epoch": 7, "pending": true, "chest_id": 2})
	var completion := {"key": "unlock:foreign", "scope": Queue.SCOPE_PERMANENT, "kind": Queue.KIND_WORLD,
		"epoch": 999, "sequence": 999, "pending": true, "chest_id": 99, "outcome": {"levels": 1, "art": texture}}
	check(reserved.complete(key, completion), "reservation completed once")
	completion.outcome.levels = 99
	var result := reserved.current()
	check(String(result.key) == key and StringName(result.scope) == Queue.SCOPE_RUN, "completion cannot replace identity")
	check(int(result.epoch) == 7 and int(result.sequence) == 0 and not bool(result.pending), "completion cannot replace epoch/order/readiness")
	check(StringName(result.kind) == Queue.KIND_CHEST, "completion cannot change presentation kind")
	check(int(result.chest_id) == 2, "completion cannot change the reserved chest")
	check(int(result.outcome.levels) == 1 and result.outcome.art == texture, "completion isolates values and shares art")
	check(not reserved.complete(key, {"outcome": {"levels": 2}}), "second completion refused")
	check(reserved.drain_permanent().is_empty() and reserved.discard_run() == 1, "run summary cannot escape terminal discard")
	var banner: Node = gp.get("banner")
	banner.call("clear")
	var shown_before: int = banner.get("shown_count")
	check(bool(banner.call("announce", &"edge:first", "Dune Survivor")), "first compact notice accepted")
	await frames(2)
	check(bool(banner.call("is_showing")), "compact notice initially visible")
	var visible_rect: Rect2 = banner.call("get_occupied_rect")
	check(visible_rect.has_area(), "visible compact notice reports HUD geometry")
	var tween: Tween = banner.get("_tween")
	banner.call("set_presentation_suppressed", 11, true)
	var elapsed := tween.get_total_elapsed_time()
	check(not bool(banner.call("is_showing")), "rich reveal suppresses compact overlay")
	var hidden_rect: Rect2 = banner.call("get_occupied_rect")
	check(not hidden_rect.has_area(), "suppressed notice occupies no HUD area")
	check(bool(banner.call("announce", &"edge:second", "Dune Survivor")), "new compact notice retained while suppressed")
	await create_timer(0.15, true, false, true).timeout
	check(is_equal_approx(tween.get_total_elapsed_time(), elapsed), "suppression pauses remaining banner time")
	check((banner.get("queue") as Array).size() == 1, "suppressed queue does not expire")
	banner.call("set_presentation_suppressed", 22, true)
	banner.call("set_presentation_suppressed", 11, false)
	check(not bool(banner.call("is_showing")), "old Arena cannot unsuppress newer reveal")
	banner.call("_show_next")
	check((banner.get("queue") as Array).size() == 1, "show-next cannot consume suppressed notice")
	banner.call("set_presentation_suppressed", 22, false)
	check(bool(banner.call("is_showing")), "last owner releases compact overlay")
	check(StringName((banner.get("_current") as Dictionary).id) == &"edge:first", "original notice resumes before queued one")
	await create_timer(0.1, true, false, true).timeout
	check(tween.get_total_elapsed_time() > elapsed, "remaining banner time resumes")
	banner.call("clear")
	banner.call("set_presentation_suppressed", 33, true)
	banner.call("announce", &"edge:third", "Dune Survivor")
	check(int(banner.get("shown_count")) == shown_before + 1 and not bool(banner.call("is_showing")), "new notice waits before first show")
	banner.call("set_presentation_suppressed", 33, false)
	check(StringName((banner.get("_current") as Dictionary).id) == &"edge:third", "waiting first notice shown on release")
	banner.call("clear")
	gp.call("end_debug_lease")
	ga.set("debug_persistence_leases", maxi(0, int(ga.get("debug_persistence_leases")) - 1))
	gl.call("end_debug_lease")
	gi.call("end_debug_lease")
	check(checks >= 28, "all edge cases completed")
	print("REWARD PRESENTATION EDGES checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
