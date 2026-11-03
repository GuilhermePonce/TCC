extends RefCounted

# Checks for the scenario benchmark: fixed scenarios, seeded repetitions and normalized metrics.

func run(check: Callable) -> void:
	var variants := BenchmarkSuite.load_variants()
	check.call(variants.size() == DirAccess.get_files_at(BenchmarkSuite.SCENARIO_DIR).size(), "every benchmark scenario loads")
	for variant: Dictionary in variants:
		var info: Dictionary = variant["benchmark"]
		check.call(BenchmarkSuite.CATEGORIES.has(info["category"]) and BenchmarkSuite.METRIC_RANGES.has(info["metric"]), "benchmark %s declares category and metric" % info["variant"])
		var first := BenchmarkSuite.repetition_definition(variant, 0)
		check.call(first == BenchmarkSuite.repetition_definition(variant, 0) and first["seed"] != BenchmarkSuite.repetition_definition(variant, 1)["seed"], "benchmark %s repetitions are seeded and reproducible" % info["variant"])
		check.call(bool(ExperimentRunner.new().load_definition(first, "FSM")["ok"]), "benchmark %s passes validation" % info["variant"])
	var combat: Dictionary = variants.filter(func(item: Dictionary) -> bool: return item["benchmark"]["variant"] == "RC1-3S")[0]
	var initial := WorldState.new()
	initial.configure_from_scenario(combat)
	var lost := WorldState.new()
	lost.configure_from_scenario(combat)
	for agent: Dictionary in lost.agents.values():
		agent["hp"] = 0
	var defeat_time := BenchmarkSuite._health(initial.agents) / 18.0
	check.call(is_equal_approx(BenchmarkSuite.survivors_life(initial, lost, defeat_time), -1.0), "fastest defeat without damage scores -1")
	var won := WorldState.new()
	won.configure_from_scenario(combat)
	for enemy: Dictionary in won.enemies.values():
		enemy["hp"] = 0
	check.call(BenchmarkSuite.survivors_life(initial, won, 30.0) > 0.0 and BenchmarkSuite.survivors_life(initial, won, 30.0) < BenchmarkSuite.survivors_life(initial, won, 10.0), "faster victories score higher")
	var timed := {"metric": "time_needed", "timeout": 60.0}
	check.call(BenchmarkSuite.score(timed, combat, initial, won, false) == 0.0, "an unfinished task scores zero time needed")
	var cells := BenchmarkSuite.aggregate([{"variant": "X", "architecture": "FSM", "score": 0.2, "success": true}, {"variant": "X", "architecture": "FSM", "score": 0.4, "success": false}])
	check.call(is_equal_approx(float(cells["X|FSM"]["mean"]), 0.3) and is_equal_approx(float(cells["X|FSM"]["sd"]), sqrt(0.02)) and int(cells["X|FSM"]["successes"]) == 1, "aggregation reports mean, sample deviation and successes")
