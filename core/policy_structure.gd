extends RefCounted
class_name PolicyStructure

# Structural comparison after Iovino et al. (2024), "Comparison between Behavior Trees and Finite
# State Machines": an engineer grows the policy step by step and each step is measured by graph
# edit distance, graphical and active elements, cyclomatic complexity, how many existing elements
# the edit touches, and the effort needed to make the policy reactive.
const DESIGN_SCENARIO := "res://scenario/benchmark/T3-A.json"
const TABLE_FILE := "2_comparacao_estrutural.txt"
const BASE := {
	"warrior": ["move", "idle", "attack_melee", "interact", "rescue"],
	"archer": ["move", "idle", "reposition", "attack_ranged", "interact", "rescue"],
	"cleric": ["move", "idle", "heal_villager", "interact", "rescue"],
}
# Development steps (cumulative), mirroring the paper: a connected high-priority behavior (recharge),
# a new task in the sequence, an alternative way to reach a goal, and a final extra behavior.
const STEPS := [
	{"name": "Base", "add": {}},
	{"name": "+Recuperar recursos", "add": {"warrior": ["recover_resources"], "archer": ["recover_resources"], "cleric": ["recover_resources"]}, "paper": "Recharge"},
	{"name": "+Destruir obstaculo", "add": {"warrior": ["attack_obstacle"]}, "paper": "Tuck arm"},
	{"name": "+Chave ou arrombar", "add": {"warrior": ["open_chest", "break_cage"], "archer": ["open_chest"], "cleric": ["open_chest"]}, "paper": "Safe Move-To"},
	{"name": "+Curar aliado", "add": {"cleric": ["heal_ally"]}, "paper": "Dock"},
]

static func run_cli(args: PackedStringArray) -> int:
	var output := ""
	for arg in args:
		if arg.begins_with("--output="):
			output = arg.trim_prefix("--output=")
		elif arg != "--structure-comparison":
			printerr("Use --structure-comparison [--output=DIR].")
			return 1
	var text := report()
	print(text)
	if not output.is_empty():
		BenchmarkSuite.write_text(output.path_join(TABLE_FILE), text)
	return 0

static func design_definition(capabilities: Dictionary) -> Dictionary:
	var definition: Dictionary = ScenarioLoader.new().load_definition(DESIGN_SCENARIO)["definition"].duplicate(true)
	for agent: Dictionary in definition["agents"]:
		agent["capabilities"] = capabilities[agent["role"]].duplicate()
		# Empty resources and a wounded warrior ground every behavior (recovery, ally healing) in the domain.
		agent["energy"] = 0
		agent["mana"] = 0
		if agent["role"] == "warrior":
			agent["hp"] = 40
	return definition

static func capabilities_at(step_index: int, include_recovery: bool = true) -> Dictionary:
	var capabilities := BASE.duplicate(true)
	for index in range(step_index + 1):
		var additions: Dictionary = STEPS[index]["add"]
		for role in additions:
			for action in additions[role]:
				if include_recovery or action != "recover_resources":
					capabilities[role].append(action)
	return capabilities

# Union of every agent's policy graph, prefixed by agent id.
static func team_graph(architecture: String, capabilities: Dictionary) -> Dictionary:
	var world := WorldState.new()
	world.configure_from_scenario(design_definition(capabilities))
	# The game always grants recovery; the design steps add it explicitly, like the paper's recharge behavior.
	for agent: Dictionary in world.agents.values():
		agent["capabilities"] = Array(capabilities[agent["role"]], TYPE_STRING, "", null)
	var perception := PerceptionComponent.new()
	var graph := {"nodes": {}, "edges": {}}
	var agent_ids := world.agents.keys()
	agent_ids.sort()
	for agent_id in agent_ids:
		var controller := AIControllerFactory.create(architecture)
		controller.initialize(str(agent_id), world)
		var part := controller.get_policy_graph(perception.build_snapshot(world, str(agent_id)))
		for node in part["nodes"]:
			graph["nodes"]["%s|%s" % [agent_id, node]] = part["nodes"][node]
		for edge: String in part["edges"]:
			graph["edges"]["%s|%s>%s|%s" % [agent_id, edge.get_slice(">", 0), agent_id, edge.substr(edge.find(">") + 1)]] = part["edges"][edge]
	return graph

# Graph edit distance with known node correspondence (labels are unique): inserted and deleted
# nodes and edges, plus relabeled edges.
static func edit_distance(a: Dictionary, b: Dictionary) -> int:
	var distance := 0
	for node in a["nodes"]:
		distance += int(not b["nodes"].has(node))
	for node in b["nodes"]:
		distance += int(not a["nodes"].has(node))
	for edge in a["edges"]:
		distance += 1 if not b["edges"].has(edge) else int(a["edges"][edge] != b["edges"][edge])
	for edge in b["edges"]:
		distance += int(not a["edges"].has(edge))
	return distance

# Existing nodes whose connections change: O(1) edits touch the insertion point, O(n) edits touch everything.
static func touched_nodes(before: Dictionary, after: Dictionary) -> int:
	var touched := {}
	for edges_pair in [[before["edges"], after["edges"]], [after["edges"], before["edges"]]]:
		for edge: String in edges_pair[0]:
			if edges_pair[1].has(edge) and edges_pair[1][edge] == edges_pair[0][edge]:
				continue
			for end in [edge.get_slice(">", 0), edge.substr(edge.find(">") + 1)]:
				if before["nodes"].has(end) and after["nodes"].has(end):
					touched[end] = true
	return touched.size()

static func graphical_elements(graph: Dictionary) -> int:
	return graph["nodes"].size() + graph["edges"].size()

# Elements a designer writes by hand: tree edges and PAL2v group-to-selector links follow from the
# structure, and GOAP fact nodes are implied by the preconditions and effects that name them.
static func active_elements(architecture: String, graph: Dictionary) -> int:
	match AIControllerFactory.normalize_architecture(architecture):
		AIControllerFactory.BT:
			return graph["nodes"].size()
		AIControllerFactory.GOAP:
			return graph["nodes"].values().filter(func(kind: String) -> bool: return kind != "fact").size() + graph["edges"].size()
		AIControllerFactory.PAL2V, AIControllerFactory.PAL2V_NO_PAN:
			return graph["nodes"].size() + graph["edges"].values().filter(func(label: String) -> bool: return label != "scored").size()
	return graphical_elements(graph)

# CC = arcs + sinks - nodes + 1 on decision-flow graphs; a BT is structured (single entry and exit), so CC = 1.
static func cyclomatic_complexity(architecture: String, graph: Dictionary) -> Variant:
	match AIControllerFactory.normalize_architecture(architecture):
		AIControllerFactory.BT:
			return 1
		AIControllerFactory.FSM:
			var sources := {}
			for edge: String in graph["edges"]:
				sources[edge.get_slice(">", 0)] = true
			var sinks: int = graph["nodes"].keys().filter(func(node: String) -> bool: return not sources.has(node)).size()
			return graph["edges"].size() + sinks - graph["nodes"].size() + 1
	return null

# Edits that turn a sequential FSM (each task state leads to the next by priority) into the reactive
# policy. BT, GOAP and PAL2v re-evaluate every decision cycle, so they are reactive by construction.
static func reactivity_effort(architecture: String, graph: Dictionary) -> int:
	if AIControllerFactory.normalize_architecture(architecture) != AIControllerFactory.FSM:
		return 0
	var sequential := {"nodes": graph["nodes"].duplicate(), "edges": {}}
	var by_agent := {}
	for node: String in graph["nodes"]:
		var agent := node.get_slice("|", 0)
		if not by_agent.has(agent):
			by_agent[agent] = []
		if node.get_slice("|", 1) not in [AITaskQuery.IDLE, AITaskQuery.DEFEATED]:
			by_agent[agent].append(node)
	for agent in by_agent:
		by_agent[agent].append("%s|%s" % [agent, AITaskQuery.IDLE])
	for agent in by_agent:
		var chain: Array = by_agent[agent]
		for index in range(chain.size() - 1):
			sequential["edges"]["%s>%s" % [chain[index], chain[index + 1]]] = graph["edges"].get("%s>%s" % [chain[index], chain[index + 1]], "TASK_AVAILABLE")
	return edit_distance(sequential, graph)

static func measure() -> Dictionary:
	var result := {}
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var rows: Array = []
		var previous := {}
		for index in range(STEPS.size()):
			var graph := team_graph(architecture, capabilities_at(index))
			var row := {
				"step": STEPS[index]["name"], "nodes": graph["nodes"].size(), "edges": graph["edges"].size(),
				"graphical": graphical_elements(graph), "active": active_elements(architecture, graph),
				"cc": cyclomatic_complexity(architecture, graph), "reactivity_effort": reactivity_effort(architecture, graph),
				"edit_distance": null if previous.is_empty() else edit_distance(previous, graph),
				"touched": null if previous.is_empty() else touched_nodes(previous, graph),
			}
			rows.append(row)
			previous = graph
		# Scalability: the same recovery behavior added to the small base and to the complete policy.
		var large_before := team_graph(architecture, capabilities_at(STEPS.size() - 1, false))
		var large_after := team_graph(architecture, capabilities_at(STEPS.size() - 1))
		result[architecture] = {"development": rows, "scalability": {
			"small_edit_distance": rows[1]["edit_distance"], "small_touched": rows[1]["touched"], "small_size": rows[0]["graphical"],
			"large_edit_distance": edit_distance(large_before, large_after), "large_touched": touched_nodes(large_before, large_after), "large_size": graphical_elements(large_before),
		}}
	return result

static func report() -> String:
	var data := measure()
	var architectures: Array = BenchmarkSuite.ARCHITECTURES
	var lines: Array[String] = []
	lines.append("COMPARACAO ESTRUTURAL DAS POLITICAS (Iovino et al., 2024, adaptado)")
	lines.append("Equipe completa (guerreiro, arqueiro, clerigo). Cada passo acrescenta comportamentos ao anterior, como um engenheiro evoluindo a politica.")
	lines.append("Por passo: GED = distancia de edicao ao passo anterior; graficos = nos + arestas; ativos = elementos escritos a mao;")
	lines.append("tocados = elementos existentes alterados pela edicao; CC = complexidade ciclomatica; reatividade = edicoes para tornar a politica reativa.")
	for architecture in architectures:
		var rows: Array = data[architecture]["development"]
		var scale: Dictionary = data[architecture]["scalability"]
		lines.append("")
		lines.append("%s:" % architecture)
		for index in range(STEPS.size()):
			var row: Dictionary = rows[index]
			var growth := "" if index == 0 else " (%+d)" % (int(row["graphical"]) - int(rows[index - 1]["graphical"]))
			var active_growth := "" if index == 0 else " (%+d)" % (int(row["active"]) - int(rows[index - 1]["active"]))
			lines.append("  %-20s GED %-4s graficos %d%s, ativos %d%s, tocados %s, CC %s, reatividade %d" % [
				STEPS[index]["name"], "-" if row["edit_distance"] == null else str(row["edit_distance"]),
				int(row["graphical"]), growth, int(row["active"]), active_growth,
				"-" if row["touched"] == null else str(row["touched"]), "N/A" if row["cc"] == null else str(row["cc"]), int(row["reactivity_effort"])])
		lines.append("  Escalabilidade (acrescentar recuperacao de recursos): politica pequena GED %d (tocados %d, tamanho %d); politica completa GED %d (tocados %d, tamanho %d)" % [
			int(scale["small_edit_distance"]), int(scale["small_touched"]), int(scale["small_size"]),
			int(scale["large_edit_distance"]), int(scale["large_touched"]), int(scale["large_size"])])
	lines.append("")
	lines.append("Notas:")
	lines.append("  GED com correspondencia de rotulos: nos e arestas inseridos ou removidos, mais arestas com condicao alterada.")
	lines.append("  Ativos: BT conta so nos (arestas da arvore vem da posicao); GOAP nao conta fatos (implicitos nas pre-condicoes);")
	lines.append("  PAL2v nao conta a ligacao grupo->seletor (implicita). FSM conta estados e transicoes.")
	lines.append("  CC so se aplica a grafos de fluxo de decisao (FSM e BT); BT estruturada tem CC = 1 por construcao.")
	lines.append("  GOAP usa o dominio levantado (sem ids de alvo) no cenario de projeto %s." % DESIGN_SCENARIO.get_file())
	return "\n".join(lines)
