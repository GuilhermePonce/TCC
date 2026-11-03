extends RefCounted

# Checks for the multidimensional evaluation (Gugliermo et al., 2024).

func run(check: Callable) -> void:
	var tree := {"nodes": {"r": "selector", "a": "condition", "b": "action", "c": "action"}, "edges": {"r>a": "child", "r>b": "child", "a>c": "child"}}
	check.call(MultidimensionalEvaluation.dimensions(tree) == {"height": 2, "width": 2}, "height and width of an acyclic policy")
	var cycle := {"nodes": {"x": "state", "y": "state"}, "edges": {"x>y": "", "y>x": ""}}
	check.call(MultidimensionalEvaluation.dimensions(cycle)["height"] == null, "cyclic policies have no height")
	check.call(is_equal_approx(MultidimensionalEvaluation.condition_to_fallback(tree), 1.0) and MultidimensionalEvaluation.condition_to_fallback(cycle) == null, "condition-to-fallback ratio only exists with fallbacks")
	var runs := [{"variant": "A", "success": true}, {"variant": "A", "success": true}, {"variant": "B", "success": true}, {"variant": "B", "success": false}]
	check.call(is_equal_approx(MultidimensionalEvaluation.robust_variant_share(runs), 50.0), "a variant is robust only when every seed succeeds")
	var runner := ExperimentRunner.new()
	check.call(bool(runner.load_definition(JSON.parse_string(FileAccess.get_file_as_string("%s/S2-A.json" % BenchmarkSuite.SCENARIO_DIR)), "FSM")["ok"]), "disrupted scenario loads")
	var summary := runner.run_to_completion()
	check.call(float(summary["disruption_time"]) > 7.9 and float(summary["reaction_time"]) >= 0.0, "reaction to the disruption is measured")
	check.call(is_equal_approx(float(summary["condition_check_frequency"]), 5.0) and float(summary["resources_spent"]) > 0.0, "FSM checks the critical condition every decision and spends resources")
	check.call(float(summary["unsafe_state_ratio"]) >= 0.0 and float(summary["unsafe_state_ratio"]) <= 1.0, "unsafe state ratio is a share of decisions")
