extends RefCounted

# Checks for the progressive complexity evaluation.

func run(check: Callable) -> void:
	var variants := BenchmarkSuite.load_variants([], ComplexityEvaluation.SCENARIO_DIR)
	check.call(variants.size() == 15, "five levels with three fixed scenarios each")
	for level in ComplexityEvaluation.LEVELS:
		check.call(variants.filter(func(variant: Dictionary) -> bool: return int(variant["benchmark"]["level"]) == level).size() == 3, "level %d has three scenarios" % level)
	for variant: Dictionary in variants:
		check.call(bool(ExperimentRunner.new().load_definition(BenchmarkSuite.repetition_definition(variant, 0), "FSM")["ok"]), "complexity scenario passes validation: %s" % variant["benchmark"]["variant"])
	var by_name := {}
	for variant: Dictionary in variants:
		by_name[variant["benchmark"]["variant"]] = variant
	for letter in ["A", "B", "C"]:
		var chained: Dictionary = by_name["L3-%s" % letter]
		var scarce: Dictionary = by_name["L4-%s" % letter]
		var dynamic: Dictionary = by_name["L5-%s" % letter]
		check.call(chained["villagers"] == scarce["villagers"] and chained["villagers"] == dynamic["villagers"] and chained["objectives"] == dynamic["objectives"], "levels 3 to 5 share the layout: %s" % letter)
		check.call(scarce["agents"].all(func(agent: Dictionary) -> bool: return float(agent["energy"]) <= 20.0) and dynamic["experiment"]["perturbations"].size() > 0 and chained["experiment"]["perturbations"].is_empty(), "level 4 adds scarcity and level 5 adds events: %s" % letter)
	var levels := {1: {"q": [100.0, 0.0]}, 5: {"q": [70.0, 5.0]}}
	check.call(is_equal_approx(float(ComplexityEvaluation.degradation(levels, "q")), -30.0), "degradation is Q at level 5 minus Q at level 1")
	check.call(ComplexityEvaluation.degradation({1: {"q": [100.0, 0.0]}}, "q") == null, "degradation needs both levels")
