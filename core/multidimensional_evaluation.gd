extends RefCounted
class_name MultidimensionalEvaluation

# Multidimensional evaluation after Gugliermo et al. (2024), "Evaluating behavior trees": each
# architecture is profiled on the functional properties (reactivity, efficiency, safety,
# correctness, robustness), measured from the benchmark runs, and on the non-functional ones
# (modularity, interpretability), measured from the policy structure. Each property uses the
# paper's General metrics (G) and, where meaningful, Application Specific ones (AS). The paper
# advises against folding the metrics into one score, so the result is a profile, not a ranking.
const TABLE_FILE := "3_avaliacao_multidimensional.txt"
# Nominal scenarios (no change during execution): correctness. Changes during execution: robustness.
const NOMINAL_SCENARIOS := ["RC1", "RC2", "T1", "T2", "T3", "S1"]
const CHANGING_SCENARIOS := ["S2", "S3"]
# Mission time is compared only where finishing sooner is the goal (not in the endurance scenario).
const TIMED_SCENARIOS := ["RC1", "RC2", "T1", "T2", "T3", "S1", "S2", "S3"]

static func run_cli(args: PackedStringArray) -> int:
	var directory := ""
	var output := ""
	for arg in args:
		if arg.begins_with("--multidimensional="):
			directory = arg.trim_prefix("--multidimensional=")
		elif arg.begins_with("--output="):
			output = arg.trim_prefix("--output=")
		else:
			printerr("Use --multidimensional=DIR_DO_BENCHMARK [--output=DIR].")
			return 1
	var runs := BenchmarkSuite.read_runs(directory)
	if runs.is_empty():
		printerr("Nenhum %s encontrado em %s" % [BenchmarkSuite.RUNS_FILE, directory])
		return 1
	var text := report(runs)
	print(text)
	BenchmarkSuite.write_text((output if not output.is_empty() else directory).path_join(TABLE_FILE), text)
	return 0

# One row per metric: [property, kind, label, better ("max"/"min"/""), {architecture: value or [mean, sd]}].
static func measure(runs: Array) -> Array:
	var rows: Array = []
	var structure := PolicyStructure.measure()
	var architectures: Array = BenchmarkSuite.ARCHITECTURES
	var by_architecture := {}
	for architecture in architectures:
		by_architecture[architecture] = runs.filter(func(run: Dictionary) -> bool: return run["architecture"] == architecture)
	var graphs := {}
	for architecture in architectures:
		graphs[architecture] = PolicyStructure.team_graph(architecture, PolicyStructure.capabilities_at(PolicyStructure.STEPS.size() - 1))

	rows.append(["Reatividade", "G", "Tempo de reacao a perturbacao (s)", "min", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].filter(func(r): return float(r["disruption_time"]) >= 0.0 and float(r["reaction_time"]) >= 0.0).map(func(r): return float(r["reaction_time"]))))])
	rows.append(["Reatividade", "G", "Frequencia de checagem da condicao critica (/s por agente)", "max", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].map(func(r): return float(r["condition_check_frequency"]))))])
	rows.append(["Reatividade", "AS", "Sucesso com perturbacao em execucao (S2, %)", "max", _per(architectures, func(a): return _rate(by_architecture[a].filter(func(r): return r["scenario"] == "S2")))])

	rows.append(["Eficiencia", "G", "Uso de recursos: tempo de missao nas vitorias (s)", "min", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].filter(func(r): return bool(r["success"]) and r["scenario"] in TIMED_SCENARIOS).map(func(r): return float(r["elapsed"]))))])
	rows.append(["Eficiencia", "G", "Uso de recursos: energia + mana gastas por execucao", "min", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].map(func(r): return float(r["resources_spent"]))))])
	rows.append(["Eficiencia", "G", "Uso de recursos: tempo computacional por decisao (us)", "min", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].map(func(r): return float(r["decision_time_us_mean"]))))])
	rows.append(["Eficiencia", "AS", "Tamanho da politica (nos + arestas)", "min", _per(architectures, func(a): return PolicyStructure.graphical_elements(graphs[a]))])
	rows.append(["Eficiencia", "AS", "Razao condicao/fallback (CFR)", "min", _per(architectures, func(a): return condition_to_fallback(graphs[a]))])

	rows.append(["Seguranca", "G", "Contagem de estados inseguros (USC, % das decisoes)", "min", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].map(func(r): return 100.0 * float(r["unsafe_state_ratio"]))))])
	rows.append(["Seguranca", "G", "Sucesso do comportamento seguro: nenhum agente perdido (%)", "max", _per(architectures, func(a): return 100.0 * by_architecture[a].filter(func(r): return int(r["agents_lost"]) == 0).size() / float(maxi(by_architecture[a].size(), 1)))])

	rows.append(["Correcao", "G", "Sucesso do comportamento desejado, cenarios nominais (%)", "max", _per(architectures, func(a): return _rate(by_architecture[a].filter(func(r): return r["scenario"] in NOMINAL_SCENARIOS)))])
	rows.append(["Correcao", "G", "Acuracia de uso dos comportamentos (objetivos cumpridos, %)", "max", _per(architectures, func(a): return BenchmarkSuite.stats(by_architecture[a].filter(func(r): return r["scenario"] in NOMINAL_SCENARIOS).map(func(r): return 100.0 * float(r["objective_accuracy"]))))])

	rows.append(["Robustez", "G", "Sucesso com mudancas durante a execucao (S2 + S3, %)", "max", _per(architectures, func(a): return _rate(by_architecture[a].filter(func(r): return r["scenario"] in CHANGING_SCENARIOS)))])
	rows.append(["Robustez", "G", "Variantes vencidas em todas as seeds (variacao de entrada, %)", "max", _per(architectures, func(a): return robust_variant_share(by_architecture[a]))])

	rows.append(["Modularidade", "G", "Granularidade de acoes (elementos de acao na politica)", "max", _per(architectures, func(a): return action_granularity(a, graphs[a]))])
	rows.append(["Modularidade", "AS", "GED medio por comportamento acrescentado", "min", _per(architectures, func(a): return _mean_edit_distance(structure[a]["development"]))])

	rows.append(["Interpretabilidade", "G", "Estudo com usuarios", "", _per(architectures, func(_a): return "nao realizado")])
	rows.append(["Interpretabilidade", "AS", "Numero de nos", "", _per(architectures, func(a): return graphs[a]["nodes"].size())])
	rows.append(["Interpretabilidade", "AS", "Altura (maior caminho da raiz)", "", _per(architectures, func(a): return dimensions(graphs[a])["height"])])
	rows.append(["Interpretabilidade", "AS", "Largura (maior nivel)", "", _per(architectures, func(a): return dimensions(graphs[a])["width"])])
	return rows

static func report(runs: Array) -> String:
	var rows := measure(runs)
	var architectures: Array = BenchmarkSuite.ARCHITECTURES
	var lines: Array[String] = []
	lines.append("AVALIACAO MULTIDIMENSIONAL (Gugliermo et al., 2024, adaptado)")
	lines.append("[G] = metrica geral da propriedade; [AS] = especifica da aplicacao; (melhor) = melhor valor entre as IAs.")
	lines.append("Fonte: %d execucoes do benchmark (media +- desvio quando ha varias) e a estrutura da politica completa da equipe." % runs.size())
	for architecture in architectures:
		lines.append("")
		lines.append("%s:" % architecture)
		var property := ""
		for row in rows:
			if row[0] != property:
				property = row[0]
				lines.append("  %s" % property)
			var mark := " (melhor)" if _best(row[4], row[3]).has(architecture) else ""
			lines.append("    [%s] %s: %s%s" % [row[1], row[2], BenchmarkSuite.format_cell(row[4][architecture]), mark])
	lines.append("")
	lines.append("Definicoes usadas neste projeto:")
	lines.append("  Reacao: tempo entre a perturbacao (S2) e a primeira decisao de um agente sobre o que ela criou (inimigo ou obstaculo novo).")
	lines.append("  Condicao critica: \"precisa recuperar recursos?\"; frequencia = decisoes que a avaliaram por segundo (maximo 5/s).")
	lines.append("  Estado inseguro: agente vivo com vida <= 25% (um passo da derrota, que e irreversivel), contado a cada decisao.")
	lines.append("  Cenarios nominais: RC1, RC2, T1, T2, T3, S1. Mudancas durante a execucao: S2 (perturbacoes) e S3 (ondas).")
	lines.append("  Granularidade: nos de acao (BT, GOAP, PAL2v) ou estados que executam uma acao (FSM).")
	lines.append("  CFR so existe em arvores com fallback (BT); altura e largura so em grafos aciclicos (a FSM e ciclica).")
	lines.append("  O artigo recomenda estudo com usuarios para interpretabilidade; as dimensoes sao apenas indicios.")
	return "\n".join(lines)

static func action_granularity(architecture: String, graph: Dictionary) -> int:
	var kind := "state" if AIControllerFactory.normalize_architecture(architecture) == AIControllerFactory.FSM else "action"
	return graph["nodes"].values().filter(func(value: String) -> bool: return value == kind).size()

static func condition_to_fallback(graph: Dictionary) -> Variant:
	var kinds: Array = graph["nodes"].values()
	var conditions := kinds.count("condition")
	var fallbacks := kinds.count("selector")
	return float(conditions) / float(fallbacks) if conditions > 0 and fallbacks > 0 else null

# Height and width of a directed acyclic graph, measured from its sources; null when it has cycles.
static func dimensions(graph: Dictionary) -> Dictionary:
	var children := {}
	var indegree := {}
	for node in graph["nodes"]:
		children[node] = []
		indegree[node] = 0
	for edge: String in graph["edges"]:
		var from := edge.get_slice(">", 0)
		var to := edge.substr(edge.find(">") + 1)
		children[from].append(to)
		indegree[to] += 1
	var depth := {}
	var queue: Array = graph["nodes"].keys().filter(func(node) -> bool: return indegree[node] == 0)
	for node in queue:
		depth[node] = 0
	var visited := 0
	while not queue.is_empty():
		var node = queue.pop_front()
		visited += 1
		for child in children[node]:
			depth[child] = maxi(int(depth.get(child, 0)), int(depth[node]) + 1)
			indegree[child] -= 1
			if indegree[child] == 0:
				queue.append(child)
	if visited < graph["nodes"].size():
		return {"height": null, "width": null}
	var levels := {}
	for node in depth:
		levels[depth[node]] = int(levels.get(depth[node], 0)) + 1
	return {"height": depth.values().max(), "width": levels.values().max()}

static func robust_variant_share(runs: Array) -> float:
	var outcomes := {}
	for run: Dictionary in runs:
		outcomes[run["variant"]] = bool(outcomes.get(run["variant"], true)) and bool(run["success"])
	return 100.0 * outcomes.values().filter(func(all_won: bool) -> bool: return all_won).size() / float(maxi(outcomes.size(), 1))

static func _mean_edit_distance(rows: Array) -> float:
	var steps := rows.filter(func(row: Dictionary) -> bool: return row["edit_distance"] != null)
	var total := 0.0
	for row: Dictionary in steps:
		total += float(row["edit_distance"])
	return total / float(maxi(steps.size(), 1))

static func _rate(runs: Array) -> Variant:
	if runs.is_empty():
		return null
	return 100.0 * runs.filter(func(run: Dictionary) -> bool: return bool(run["success"])).size() / float(runs.size())

static func _per(architectures: Array, compute: Callable) -> Dictionary:
	var result := {}
	for architecture in architectures:
		result[architecture] = compute.call(architecture)
	return result

static func _value(cell: Variant) -> Variant:
	return cell[0] if cell is Array else cell

static func _best(cells: Dictionary, better: String) -> Array:
	if better.is_empty():
		return []
	var values := cells.values().map(_value).filter(func(value) -> bool: return value is float or value is int)
	if values.is_empty():
		return []
	var target: float = values.max() if better == "max" else values.min()
	return cells.keys().filter(func(key) -> bool: var value = _value(cells[key]); return (value is float or value is int) and absf(float(value) - target) <= 0.0005 * maxf(absf(target), 1.0))

