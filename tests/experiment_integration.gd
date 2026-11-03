extends RefCounted

# Integrity checks for the two evaluations: the scenario benchmark and the structural comparison.
var failures: Array[String] = []
var checks: int = 0

func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		printerr("FAIL: %s" % message)

func _definition(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [BenchmarkSuite.SCENARIO_DIR, name]))

func run(_tree: SceneTree) -> int:
	_test_repeatability()
	_test_perturbations()
	_test_validation()
	_test_pal2v()
	load("res://tests/mechanics_checks.gd").new().run(_check)
	load("res://tests/benchmark_checks.gd").new().run(_check)
	load("res://tests/structure_checks.gd").new().run(_check)
	load("res://tests/multidimensional_checks.gd").new().run(_check)
	load("res://tests/complexity_checks.gd").new().run(_check)
	print("Integration checks: %d; failures: %d" % [checks, failures.size()])
	return 0 if failures.is_empty() else 1

# The same scenario and seed always produce the same run.
func _test_repeatability() -> void:
	var definition := _definition("RC1-1L3S")
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var worlds: Array = []
		var summaries: Array = []
		for repetition in range(2):
			var runner := ExperimentRunner.new()
			_check(bool(runner.load_definition(definition, architecture)["ok"]), "scenario loads: %s" % architecture)
			var summary := runner.run_to_completion()
			summaries.append([summary["success"], summary["elapsed"], summary["resources_spent"], summary["unsafe_state_ratio"]])
			worlds.append(var_to_str([runner.world.agents, runner.world.enemies, runner.world.villagers, runner.world.obstacles, runner.world.cages, runner.world.chests]))
		_check(worlds[0] == worlds[1] and summaries[0] == summaries[1], "same seed reproduces the run: %s" % architecture)
		_check(bool(summaries[0][0]), "direct combat is won: %s" % architecture)

func _test_perturbations() -> void:
	var definition := _definition("S2-B")
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var runner := ExperimentRunner.new()
		_check(bool(runner.load_definition(definition, architecture)["ok"]), "perturbed scenario loads: %s" % architecture)
		var summary := runner.run_to_completion()
		_check(bool(summary["success"]) and float(summary["elapsed"]) > 6.0, "perturbed mission recovers and finishes after the disruption: %s" % architecture)
		_check(runner.world.obstacles.has("obstacle_02") and not runner.world.agents["archer"]["capabilities"].has("attack_ranged"), "disruptions change the world: %s" % architecture)
	var pending := _definition("T2-A")
	pending["experiment"]["perturbations"] = [{"id": "late", "type": "injure_ally", "decision_cycle": 1000, "target_id": "warrior", "hp": 100}]
	var waiting := ExperimentRunner.new()
	_check(bool(waiting.load_definition(pending)["ok"]), "pending event scenario loads")
	_check(not bool(waiting.run_to_completion(20.0)["success"]), "mission cannot finish before a scheduled disruption")

func _test_validation() -> void:
	var invalid := _definition("T1-A")
	invalid["experiment"]["perturbations"] = [{"id": "bad", "type": "reduce_resource", "decision_cycle": 1}]
	_check(not bool(ExperimentRunner.new().load_definition(invalid)["ok"]), "malformed disruption rejected before execution")
	for event in [{"time": 1.0, "type": "unknown"}, {"time": 1.0, "type": "spawn_enemy"}, {"time": -1.0, "type": "spawn_enemy"}]:
		var scheduled := _definition("T1-A")
		scheduled["events"] = [event]
		_check(not bool(ScenarioValidator.new().validate(scheduled)["valid"]), "invalid scheduled event rejected")
	var duplicate := _definition("T1-A")
	duplicate["agents"][1]["id"] = duplicate["agents"][0]["id"]
	_check(not bool(ScenarioValidator.new().validate(duplicate)["valid"]), "duplicate entity IDs rejected")
	_check(not bool(ExperimentRunner.new().load_definition(_definition("T1-A"), "unknown")["ok"]), "unknown architecture rejected")

func _test_pal2v() -> void:
	for case in [[1.0, 0.0, 1.0], [0.0, 1.0, 0.0], [1.0, 1.0, 0.5], [0.0, 0.0, 0.5], [0.5, 0.5, 0.5]]:
		_check(is_equal_approx(PAL2vPAN.analyze(case[0], case[1])["mu_er"], case[2]), "PAN output at canonical evidence pair")
	var corrected := PAL2vPAN.analyze(0.8, 0.4)
	_check(absf(corrected["mu_er"] - (1.0 - sqrt(0.4) / 2.0)) < 0.000001, "PAN applies geometric contradiction correction")
	_check(is_equal_approx(corrected["dc"], 0.4) and is_equal_approx(corrected["dct"], 0.2), "PAL2v certainty and contradiction degrees")
	for mu_index in range(0, 101, 5):
		for lambda_index in range(0, 101, 5):
			var mu := float(mu_index) / 100.0
			var contrary := float(lambda_index) / 100.0
			var pan := PAL2vPAN.analyze(mu, contrary)
			var uncorrected := (mu - contrary + 1.0) / 2.0
			_check(pan["mu_er"] >= minf(0.5, uncorrected) - 1e-12 and pan["mu_er"] <= maxf(0.5, uncorrected) + 1e-12 and is_equal_approx(pan["mu_er"] + PAL2vPAN.analyze(contrary, mu)["mu_er"], 1.0), "PAN bounds and evidence-negation symmetry")
	_check(not PAL2vPAN.analyze(NAN, 0.5)["ok"] and not PAL2vPAN.analyze(-0.1, 0.5)["ok"] and not PAL2vPAN.analyze(0.5, 1.1)["ok"], "PAN rejects evidence outside the unit interval")
	var evidence := PAL2vEvidence.build("attack_melee", {"threat": 0.9, "goal": 1.0, "exposure": 0.8, "cost": 0.1})
	_check(evidence["mu"] == 1.0 and evidence["lambda"] == 0.8, "favorable and contrary evidence remain independent")
	var averaged := PAL2vEvidence.build("attack_melee", {"threat": 0.9, "goal": 1.0, "exposure": 0.8, "cost": 0.1}, "mean_favorable")
	_check(is_equal_approx(averaged["mu"], 0.95) and averaged["lambda"] == 0.8, "mean aggregation averages support but keeps the strongest contrary source")
	for invalid in [null, false, "0.8", NAN, -0.1, 1.1]:
		_check(not PAL2vEvidence.build("attack_melee", {"threat": invalid, "goal": 1.0, "exposure": 0.0, "cost": 0.0}).get("ok", true), "evidence rejects malformed indicators")
	var spender := {"energy": 18.0, "max_energy": 100.0, "melee_energy_cost": 18.0}
	_check(is_equal_approx(ResourceRules.relative_cost(spender, "attack_melee", "capacity"), 0.18), "capacity cost is the fraction of capacity used")
	var controller := PAL2vController.new()
	var epsilon := controller.settings.tie_epsilon
	var candidates: Array = []
	for index in range(3):
		candidates.append({"candidate_id": str(index), "task_name": "attack", "target_id": str(index), "pan": {"mu_er": 0.6 + float(index) * epsilon * 0.75}})
	_check(controller._select_candidate(candidates, "mu_er", "attack|1")["candidate_id"] == "1", "ties use the actual maximum and retain a still-tied target")
	candidates.reverse()
	_check(controller._select_candidate(candidates, "mu_er", "attack|1")["candidate_id"] == "1", "near-tie selection is independent of input order")
	_check(controller._select_candidate(candidates, "mu_er", "attack|0")["candidate_id"] == "1", "tie retention excludes candidates below the maximum")
	for invalid in [["tie_epsilon", -0.1], ["movement_margin", -1.0], ["movement_prediction_seconds", 0.0], ["reference_enemy_damage", 0.0], ["evidence_aggregation", "median"]]:
		var settings := PAL2vSettings.new()
		settings.set(invalid[0], invalid[1])
		_check(not settings.validation_error().is_empty(), "invalid PAL2v setting rejected: %s" % invalid[0])
