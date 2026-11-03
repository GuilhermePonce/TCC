extends RefCounted

# Checks for the structural policy comparison (graph edit distance, elements, cyclomatic complexity).

func run(check: Callable) -> void:
	var a := {"nodes": {"x": "state", "y": "state"}, "edges": {"x>y": "TASK_AVAILABLE"}}
	var b := {"nodes": {"x": "state", "y": "state", "z": "state"}, "edges": {"x>y": "NO_TASK", "y>z": "TASK_AVAILABLE"}}
	check.call(PolicyStructure.edit_distance(a, a) == 0, "identical policies have edit distance zero")
	check.call(PolicyStructure.edit_distance(a, b) == 3 and PolicyStructure.edit_distance(b, a) == 3, "edit distance counts inserted nodes, edges and relabeled edges symmetrically")
	check.call(PolicyStructure.touched_nodes(a, b) == 2, "touched nodes are existing nodes whose links change")
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var base := PolicyStructure.team_graph(architecture, PolicyStructure.capabilities_at(0))
		var grown := PolicyStructure.team_graph(architecture, PolicyStructure.capabilities_at(1))
		check.call(not base["nodes"].is_empty() and base["edges"].keys().all(func(edge: String) -> bool: return base["nodes"].has(edge.get_slice(">", 0)) and base["nodes"].has(edge.substr(edge.find(">") + 1))), "policy graph is well formed: %s" % architecture)
		check.call(PolicyStructure.edit_distance(base, grown) > 0, "adding recovery changes the policy: %s" % architecture)
		check.call(base == PolicyStructure.team_graph(architecture, PolicyStructure.capabilities_at(0)), "policy graph is deterministic: %s" % architecture)
	var bt := PolicyStructure.team_graph("BT", PolicyStructure.capabilities_at(0))
	check.call(PolicyStructure.cyclomatic_complexity("BT", bt) == 1 and PolicyStructure.reactivity_effort("BT", bt) == 0, "a behavior tree is structured and reactive by construction")
	check.call(bt["edges"].size() == bt["nodes"].size() - PolicyStructure.BASE.size(), "the team graph is one tree per agent")
	var fsm := PolicyStructure.team_graph("FSM", PolicyStructure.capabilities_at(0))
	check.call(PolicyStructure.reactivity_effort("FSM", fsm) > 0, "a reactive FSM needs extra transitions over a sequential one")
