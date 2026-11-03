extends RefCounted
class_name ComplexityEvaluation

# Progressive complexity: five difficulty levels of fixed scenarios (three variants each), every
# architecture repeated with varied seeds. The main indicator is the objective completion rate Q;
# secondary ones are the cost of the actions (energy + mana) and the time to complete. Degradation
# is Delta Q = Q(level 5) - Q(level 1): the smaller the loss, the more robust to growing difficulty.
# Levels 3 to 5 share the same three layouts, so each step isolates one factor (scarcity, then events).
const SCENARIO_DIR := "res://scenario/complexity"
const RUNS_FILE := "complexity_runs.json"
const TABLE_FILE := "4_complexidade_progressiva.txt"
const LEVELS := [1, 2, 3, 4, 5]

static func is_command(args: PackedStringArray) -> bool:
	return Array(args).any(func(arg: String) -> bool: return arg == "--complexity" or arg.begins_with("--complexity=") or arg.begins_with("--complexity-table="))

static func run_cli(args: PackedStringArray) -> int:
	return BenchmarkSuite.run_suite_cli(args, true)

# Per architecture and level: Q (objective completion, %), success, action cost and time to complete.
static func measure(runs: Array) -> Dictionary:
	var result := {}
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var own := runs.filter(func(run: Dictionary) -> bool: return run["architecture"] == architecture)
		if own.is_empty():
			continue
		result[architecture] = {}
		for level in LEVELS:
			var at_level := own.filter(func(run: Dictionary) -> bool: return int(run["level"]) == level)
			if at_level.is_empty():
				continue
			result[architecture][level] = {
				"q": BenchmarkSuite.stats(at_level.map(func(run: Dictionary) -> float: return 100.0 * float(run["objective_accuracy"]))),
				"successes": at_level.filter(func(run: Dictionary) -> bool: return bool(run["success"])).size(),
				"runs": at_level.size(),
				"cost": BenchmarkSuite.stats(at_level.map(func(run: Dictionary) -> float: return float(run["resources_spent"]))),
				"time": BenchmarkSuite.stats(at_level.filter(func(run: Dictionary) -> bool: return bool(run["success"])).map(func(run: Dictionary) -> float: return float(run["elapsed"]))),
			}
	return result

static func degradation(levels: Dictionary, key: String, first: int = 1, last: int = 5) -> Variant:
	if not levels.has(first) or not levels.has(last) or levels[first][key] == null or levels[last][key] == null:
		return null
	return float(levels[last][key][0]) - float(levels[first][key][0])

static func report(runs: Array) -> String:
	var data := measure(runs)
	var conditions := {}
	var repetitions := 0
	for run: Dictionary in runs:
		repetitions = maxi(repetitions, int(run["repetition"]) + 1)
	for variant: Dictionary in BenchmarkSuite.load_variants([], SCENARIO_DIR):
		conditions[int(variant["benchmark"]["level"])] = "%s (%s)" % [variant["benchmark"]["title"], variant["benchmark"]["conditions"]]
	var lines: Array[String] = []
	lines.append("COMPLEXIDADE PROGRESSIVA (cinco niveis de dificuldade)")
	lines.append("Cada nivel: 3 cenarios fixos x %d repeticoes com seed variada por IA. Niveis 3 a 5 usam os mesmos mapas encadeados." % repetitions)
	lines.append("Indicador principal: Q = taxa de conclusao dos objetivos (%). Secundarios: custo das acoes (energia + mana) e tempo para concluir (s, so vitorias).")
	lines.append("Degradacao: Delta Q = Q(nivel 5) - Q(nivel 1); quanto menor a perda, maior a robustez ao aumento da dificuldade.")
	for level in LEVELS:
		lines.append("  Nivel %d - %s" % [level, conditions.get(level, "")])
	for architecture in data:
		var levels: Dictionary = data[architecture]
		lines.append("")
		lines.append("%s:" % architecture)
		for level in LEVELS:
			if not levels.has(level):
				continue
			var cell: Dictionary = levels[level]
			lines.append("  Nivel %d: Q %s %%, sucesso %d/%d, custo das acoes %s, tempo para concluir %s s" % [level, BenchmarkSuite.format_cell(cell["q"]), int(cell["successes"]), int(cell["runs"]), BenchmarkSuite.format_cell(cell["cost"]), BenchmarkSuite.format_cell(cell["time"])])
		var steps: Array[String] = []
		for index in range(1, LEVELS.size()):
			var step: Variant = degradation(levels, "q", LEVELS[index - 1], LEVELS[index])
			steps.append("%d->%d %s" % [LEVELS[index - 1], LEVELS[index], "N/A" if step == null else "%+.1f" % step])
		var delta_q: Variant = degradation(levels, "q")
		var delta_cost: Variant = degradation(levels, "cost")
		var delta_time: Variant = degradation(levels, "time")
		lines.append("  Degradacao: Delta Q = %s p.p. (por nivel: %s); Delta custo = %s; Delta tempo = %s s" % [
			"N/A" if delta_q == null else "%+.1f" % delta_q, ", ".join(steps),
			"N/A" if delta_cost == null else "%+.1f" % delta_cost, "N/A" if delta_time == null else "%+.2f" % delta_time])
	lines.append("")
	lines.append("Observacao: aumentar a dificuldade do cenario nao e o mesmo que aumentar a complexidade estrutural do codigo;")
	lines.append("a manutencao e a expansao das regras sao medidas a parte na comparacao estrutural (2_comparacao_estrutural.txt).")
	return "\n".join(lines)
