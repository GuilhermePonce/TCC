extends RefCounted
class_name BenchmarkSuite

# Scenario benchmark after Uriarte and Ontanon (2015): fixed scenarios grouped by category, each
# variant scored by one normalized metric (higher is better), repeated with varied seeds and
# reported as mean +- standard deviation per architecture.
const SCENARIO_DIR := "res://scenario/benchmark"
const RUNS_FILE := "benchmark_runs.json"
const TABLE_FILE := "1_benchmark.txt"
const DEFAULT_REPETITIONS := 10
const ARCHITECTURES := ["FSM", "BT", "GOAP", "PAL2V", "PAL2V_NO_PAN"]
# Each repetition shifts agents and enemies by up to this many pixels around the fixed layout.
const POSITION_JITTER := 16.0
const ENEMY_ATTACK_INTERVAL := 1.0
const CATEGORIES := {"reactive_control": "Controle reativo", "tactics": "Tatica", "strategy": "Estrategia"}
const METRIC_RANGES := {"survivors_life": "[-1,1]", "time_survived": "[0,1]", "time_needed": "[0,1]", "recovery_time": "[0,1]", "units_lost": "[-1,1]"}
const METRIC_NAMES := {"survivors_life": "vida dos sobreviventes", "time_survived": "tempo sobrevivido", "time_needed": "tempo necessario", "recovery_time": "tempo de recuperacao", "units_lost": "unidades perdidas"}

static func is_benchmark_command(args: PackedStringArray) -> bool:
	return Array(args).any(func(arg: String) -> bool: return arg.begins_with("--benchmark"))

static func run_cli(args: PackedStringArray) -> int:
	return run_suite_cli(args, false)

# Command line shared by the benchmark and the progressive complexity: both run fixed scenario
# variants x repetitions x architectures with run_variant, save the runs and write a report.
static func run_suite_cli(args: PackedStringArray, complexity: bool) -> int:
	var command := "--complexity" if complexity else "--benchmark"
	var directory: String = ComplexityEvaluation.SCENARIO_DIR if complexity else SCENARIO_DIR
	var runs_file: String = ComplexityEvaluation.RUNS_FILE if complexity else RUNS_FILE
	var table_file: String = ComplexityEvaluation.TABLE_FILE if complexity else TABLE_FILE
	var options := {"repetitions": DEFAULT_REPETITIONS, "architectures": ARCHITECTURES.duplicate(), "filter": [], "output": ""}
	for arg in args:
		if arg == command or arg == "--all-architectures":
			continue
		if arg.begins_with(command + "-table="):
			options["table"] = arg.trim_prefix(command + "-table=")
		elif arg.begins_with(command + "="):
			options["filter"] = Array(arg.trim_prefix(command + "=").split(",", false))
		elif arg.begins_with("--repetitions=") and arg.trim_prefix("--repetitions=").is_valid_int() and int(arg.trim_prefix("--repetitions=")) > 0:
			options["repetitions"] = int(arg.trim_prefix("--repetitions="))
		elif arg.begins_with("--architecture="):
			var architecture := AIControllerFactory.normalize_architecture(arg.trim_prefix("--architecture="))
			options["architectures"] = ARCHITECTURES.filter(func(name: String) -> bool: return AIControllerFactory.normalize_architecture(name) == architecture)
			if architecture.is_empty():
				printerr("Arquitetura desconhecida: %s" % arg)
				return 1
		elif arg.begins_with("--output="):
			options["output"] = arg.trim_prefix("--output=")
		else:
			printerr("Argumento invalido: %s. Use %s[=prefixos] --repetitions=N --architecture=X --output=DIR ou %s-table=DIR." % [arg, command, command])
			return 1
	if options.has("table"):
		var saved := read_runs(str(options["table"]), runs_file)
		if saved.is_empty():
			printerr("Nenhum %s encontrado em %s" % [runs_file, options["table"]])
			return 1
		var saved_text := ComplexityEvaluation.report(saved) if complexity else table(saved)
		print(saved_text)
		write_text(str(options["table"]).path_join(table_file), saved_text)
		return 0
	var variants := load_variants(options["filter"], directory)
	if variants.is_empty():
		printerr("Nenhum cenario selecionado.")
		return 1
	var output := str(options["output"])
	if output.is_empty():
		output = "user://%s_%d" % ["complexidade" if complexity else "benchmark", Time.get_unix_time_from_system()]
	if FileAccess.file_exists(ProjectSettings.globalize_path(output.path_join(runs_file))):
		printerr("Ja existem resultados em %s" % output)
		return 1
	var runs: Array = []
	for variant: Dictionary in variants:
		for repetition in range(int(options["repetitions"])):
			for architecture in options["architectures"]:
				var run := run_variant(variant, str(architecture), repetition)
				runs.append(run)
				var measure := "Q = %5.1f%%" % (100.0 * float(run["objective_accuracy"])) if complexity else "%s = %+.4f" % [run["metric"], float(run["score"])]
				print("%-9s %-13s rep %2d | %s | %s" % [run["variant"], run["architecture"], repetition, measure, "sucesso" if run["success"] else str(run["failure_reason"])])
	var label := {"evaluation": "progressive_complexity"} if complexity else {"benchmark": "uriarte_ontanon_2015_adapted"}
	label.merge({"repetitions": options["repetitions"], "position_jitter": POSITION_JITTER, "runs": runs})
	write_text(output.path_join(runs_file), JSON.stringify(label, "\t"))
	var text := ComplexityEvaluation.report(runs) if complexity else table(runs)
	print(text)
	write_text(output.path_join(table_file), text)
	print("Resultados: %s" % ProjectSettings.globalize_path(output))
	return 0

static func load_variants(filter: Array = [], directory: String = SCENARIO_DIR) -> Array:
	var names := Array(DirAccess.get_files_at(directory)).filter(func(name: String) -> bool: return name.ends_with(".json"))
	names.sort()
	var variants: Array = []
	for name: String in names:
		var variant := name.trim_suffix(".json")
		if not filter.is_empty() and not filter.any(func(prefix: String) -> bool: return variant.begins_with(prefix)):
			continue
		var loaded := ScenarioLoader.new().load_definition(directory.path_join(name))
		if bool(loaded.get("ok", false)):
			variants.append(loaded["definition"])
		else:
			printerr("Cenario de benchmark invalido: %s %s" % [name, str(loaded.get("validation", {}))])
	return variants

# Same layout, new seed: the seed changes the execution order and shifts agents and enemies slightly.
static func repetition_definition(definition: Dictionary, repetition: int) -> Dictionary:
	var result := definition.duplicate(true)
	result["seed"] = ExperimentSeeds.derive([int(definition.get("seed", 1)), "benchmark_repetition", repetition])
	var rng := RandomNumberGenerator.new()
	rng.seed = int(result["seed"])
	var size := WorldState.to_vector2(result.get("map_size", [960, 640]))
	for collection in ["agents", "enemies"]:
		for entity: Dictionary in result.get(collection, []):
			var position := WorldState.to_vector2(entity["position"]) + Vector2(rng.randf_range(-POSITION_JITTER, POSITION_JITTER), rng.randf_range(-POSITION_JITTER, POSITION_JITTER))
			entity["position"] = [snappedf(clampf(position.x, 16.0, size.x - 16.0), 0.01), snappedf(clampf(position.y, 16.0, size.y - 16.0), 0.01)]
	return result

static func run_variant(variant: Dictionary, architecture: String, repetition: int) -> Dictionary:
	var info: Dictionary = variant["benchmark"]
	var definition := repetition_definition(variant, repetition)
	var initial := WorldState.new()
	initial.configure_from_scenario(definition)
	var runner := ExperimentRunner.new()
	var loaded := runner.load_definition(definition, architecture)
	var row := {"variant": info["variant"], "scenario": info["scenario"], "category": info["category"], "title": info["title"], "metric": info["metric"], "architecture": architecture, "repetition": repetition, "seed": definition["seed"]}
	if info.has("level"):
		row["level"] = int(info["level"])
	if not bool(loaded.get("ok", false)):
		row.merge({"success": false, "failure_reason": "invalid_scenario", "score": _worst(str(info["metric"])), "elapsed": 0.0, "validation": loaded.get("validation", {})})
		return row
	var timeout := float(info.get("timeout", 60.0))
	var summary := runner.run_to_completion(timeout)
	row["success"] = bool(summary.get("success", false))
	row["failure_reason"] = str(summary.get("failure_reason", ""))
	row["elapsed"] = runner.world.elapsed_time
	row["score"] = score(info, definition, initial, runner.world, row["success"])
	for field in ["decision_time_us_mean", "condition_check_frequency", "unsafe_state_ratio", "resources_spent", "disruption_time", "reaction_time"]:
		row[field] = summary[field]
	row["agents_lost"] = runner.world.agents.values().filter(func(agent: Dictionary) -> bool: return not bool(agent["alive"])).size()
	# Accuracy for behavior usage: share of the mission's sub-behaviors (objectives) carried out.
	row["objective_accuracy"] = float(runner.world.objectives.filter(func(objective: String) -> bool: return runner.world.is_objective_complete(objective)).size()) / float(maxi(runner.world.objectives.size(), 1))
	return row

static func score(info: Dictionary, definition: Dictionary, initial: WorldState, final: WorldState, success: bool) -> float:
	var timeout := float(info.get("timeout", 60.0))
	var elapsed := minf(final.elapsed_time, timeout)
	match str(info["metric"]):
		"survivors_life":
			return survivors_life(initial, final, elapsed)
		"time_survived":
			return 1.0 if success else clampf(elapsed / timeout, 0.0, 1.0)
		"time_needed":
			return clampf((timeout - elapsed) / timeout, 0.0, 1.0) if success else 0.0
		"recovery_time":
			var disruption := float(info.get("disruption_time", 0.0))
			return clampf((timeout - elapsed) / (timeout - disruption), 0.0, 1.0) if success else 0.0
		"units_lost":
			var enemies_max := initial.enemies.size() + _scheduled_enemies(definition)
			var enemies_lost := final.enemies.values().filter(func(enemy: Dictionary) -> bool: return not bool(enemy["alive"])).size()
			var agents_lost := final.agents.values().filter(func(agent: Dictionary) -> bool: return not bool(agent["alive"])).size()
			return float(enemies_lost) / float(maxi(enemies_max, 1)) - float(agents_lost) / float(maxi(initial.agents.size(), 1))
	return 0.0

# Survivor's life (modified LTD2): square-rooted remaining health of each side per second,
# normalized by the fastest possible defeat (lower bound) or victory (upper bound).
static func survivors_life(initial: WorldState, final: WorldState, elapsed: float) -> float:
	var value := (_root_health(final.agents) - _root_health(final.enemies)) / maxf(elapsed, 1.0 / 30.0)
	var agent_health := _health(initial.agents)
	var enemy_health := _health(initial.enemies)
	var enemy_dps := 0.0
	for enemy: Dictionary in initial.enemies.values():
		enemy_dps += float(enemy["attack_damage"]) / ENEMY_ATTACK_INTERVAL
	var agent_dps := 0.0
	for agent: Dictionary in initial.agents.values():
		agent_dps += maxf(float(agent.get("melee_damage", 0)) / ActionExecutor.ATTACK_COOLDOWN, float(agent.get("ranged_damage", 0)) / ActionExecutor.RANGED_COOLDOWN)
	var lower := -_root_health(initial.enemies) / (agent_health / maxf(enemy_dps, 0.001))
	var upper := _root_health(initial.agents) / (enemy_health / maxf(agent_dps, 0.001))
	return clampf(value / absf(lower) if value <= 0.0 else value / absf(upper), -1.0, 1.0)

static func _root_health(collection: Dictionary) -> float:
	var total := 0.0
	for entity: Dictionary in collection.values():
		total += sqrt(maxf(float(entity["hp"]), 0.0))
	return total

static func _health(collection: Dictionary) -> float:
	var total := 0.0
	for entity: Dictionary in collection.values():
		total += float(entity["hp"])
	return total

static func _scheduled_enemies(definition: Dictionary) -> int:
	var count := 0
	for event: Dictionary in definition.get("events", []):
		count += int(str(event.get("type", "")) == "spawn_enemy")
	for event: Dictionary in definition.get("experiment", {}).get("perturbations", []):
		count += int(str(event.get("type", "")) == "spawn_enemy")
	return count

static func _worst(metric: String) -> float:
	return -1.0 if METRIC_RANGES.get(metric, "[0,1]") == "[-1,1]" else 0.0

static func read_runs(directory: String, file_name: String = RUNS_FILE) -> Array:
	var runs: Array = []
	var absolute := ProjectSettings.globalize_path(directory)
	if FileAccess.file_exists(absolute.path_join(file_name)):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(absolute.path_join(file_name)))
		if parsed is Dictionary:
			runs.append_array(parsed.get("runs", []))
	for child in DirAccess.get_directories_at(absolute):
		runs.append_array(read_runs(absolute.path_join(child), file_name))
	return runs

static func aggregate(runs: Array) -> Dictionary:
	var cells := {}
	for run: Dictionary in runs:
		var key := "%s|%s" % [run["variant"], run["architecture"]]
		if not cells.has(key):
			cells[key] = {"scores": [], "successes": 0}
		cells[key]["scores"].append(float(run["score"]))
		cells[key]["successes"] += int(bool(run["success"]))
	for key in cells:
		var summary: Array = stats(cells[key]["scores"])
		cells[key]["mean"] = summary[0]
		cells[key]["sd"] = summary[1]
		cells[key]["n"] = cells[key]["scores"].size()
	return cells

# Mean and sample standard deviation, or null without values.
static func stats(values: Array) -> Variant:
	if values.is_empty():
		return null
	var mean := 0.0
	for value in values:
		mean += float(value)
	mean /= float(values.size())
	var variance := 0.0
	for value in values:
		variance += pow(float(value) - mean, 2.0)
	return [mean, sqrt(variance / float(values.size() - 1)) if values.size() > 1 else 0.0]

static func format_cell(cell: Variant) -> String:
	if cell == null:
		return "N/A"
	if cell is Array:
		return "%.2f +- %.2f" % [float(cell[0]), float(cell[1])]
	if cell is float:
		return "%.2f" % cell
	return str(cell)

# Report grouped by methodology, then by architecture: every scenario score of one AI together.
static func table(runs: Array) -> String:
	var cells := aggregate(runs)
	var architectures: Array = ARCHITECTURES.filter(func(name: String) -> bool: return runs.any(func(run: Dictionary) -> bool: return run["architecture"] == name))
	var variants := {}
	for run: Dictionary in runs:
		variants[run["variant"]] = run
	var ordered := variants.keys()
	ordered.sort_custom(func(a: String, b: String) -> bool: return _category_order(variants[a]) < _category_order(variants[b]) or _category_order(variants[a]) == _category_order(variants[b]) and a < b)
	var repetitions := 0
	for cell: Dictionary in cells.values():
		repetitions = maxi(repetitions, int(cell["n"]))
	var equivalence := _equivalence(runs, architectures)
	var lines: Array[String] = []
	lines.append("BENCHMARK POR CENARIO (Uriarte e Ontanon, 2015, adaptado)")
	lines.append("Cada valor: media +- desvio padrao de %d repeticoes com seed variada, e sucessos no cenario." % repetitions)
	lines.append("Valores maiores sao sempre melhores. Em metricas [-1,1], negativo = a IA nao cumpriu o cenario.")
	for architecture in architectures:
		lines.append("")
		lines.append("%s:" % architecture)
		var category := ""
		var won := 0
		var total := 0
		for variant in ordered:
			var info: Dictionary = variants[variant]
			var cell: Dictionary = cells.get("%s|%s" % [variant, architecture], {})
			if cell.is_empty():
				continue
			if info["category"] != category:
				category = info["category"]
				lines.append("  %s" % CATEGORIES.get(category, category))
			won += int(cell["successes"])
			total += int(cell["n"])
			lines.append("    %-9s %+.4f +- %.4f  (%d/%d sucessos)  %s %s" % [variant, float(cell["mean"]), float(cell["sd"]), int(cell["successes"]), int(cell["n"]), METRIC_NAMES.get(info["metric"], info["metric"]), METRIC_RANGES.get(info["metric"], "")])
		lines.append("  Sucesso total: %d/%d (%.1f%%)" % [won, total, 100.0 * won / maxf(total, 1.0)])
		var same: Array[String] = []
		for other in architectures:
			if other != architecture:
				same.append("%s %.1f%%" % [other, float(equivalence["%s|%s" % [architecture, other]])])
		lines.append("  Equivalencia de comportamento com as demais (mesmo resultado e pontuacao, Iovino et al., 2024): %s" % ", ".join(same))
	lines.append("")
	lines.append("Cenarios e metricas:")
	var described := {}
	for variant in ordered:
		var info: Dictionary = variants[variant]
		if described.has(info["scenario"]):
			continue
		described[info["scenario"]] = true
		lines.append("  %s - %s: %s %s" % [info["scenario"], info["title"], METRIC_NAMES.get(info["metric"], info["metric"]), METRIC_RANGES.get(info["metric"], "")])
	return "
".join(lines)

# Share of paired runs (same scenario and seed) with the same outcome and score, per pair of architectures.
static func _equivalence(runs: Array, architectures: Array) -> Dictionary:
	var outcomes := {}
	for run: Dictionary in runs:
		outcomes["%s|%s|%d" % [run["architecture"], run["variant"], int(run["repetition"])]] = [bool(run["success"]), snappedf(float(run["score"]), 0.000001)]
	var result := {}
	for first in architectures:
		for second in architectures:
			var same := 0
			var pairs := 0
			for key: String in outcomes:
				if not key.begins_with(first + "|"):
					continue
				var other := "%s|%s" % [second, key.substr(key.find("|") + 1)]
				if outcomes.has(other):
					pairs += 1
					same += int(outcomes[key] == outcomes[other])
			result["%s|%s" % [first, second]] = 100.0 * same / pairs if pairs > 0 else 0.0
	return result

static func _category_order(run: Dictionary) -> int:
	return CATEGORIES.keys().find(run["category"])

static func write_text(path: String, text: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var file := FileAccess.open(absolute, FileAccess.WRITE)
	if file != null:
		file.store_string(text + "\n")
