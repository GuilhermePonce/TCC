extends RefCounted

const MAX_EXPANSIONS := 512
const MAX_OPEN_NODES := 512
const MAX_PLAN_LENGTH := 64

func plan(world_state: Dictionary, goals: Array, actions: Array) -> Dictionary:
	var ordered_goals := goals.duplicate()
	ordered_goals.sort_custom(func(a, b) -> bool:
		if a.deadline != b.deadline:
			return a.deadline < b.deadline
		if a.priority == b.priority:
			return a.goal_id() < b.goal_id()
		return a.priority > b.priority
	)
	var total_expanded := 0
	var total_considered := 0
	var failure_reasons := PackedStringArray()
	var index := 0
	while index < ordered_goals.size():
		var group_priority: int = ordered_goals[index].priority
		var group_deadline: float = ordered_goals[index].deadline
		var best_result: Dictionary = {}
		while index < ordered_goals.size() and ordered_goals[index].priority == group_priority and ordered_goals[index].deadline == group_deadline:
			var goal = ordered_goals[index]
			index += 1
			if goal.is_satisfied(world_state):
				continue
			var result := _plan_for_goal(world_state, goal, actions)
			total_expanded += int(result.get("nodes_expanded", 0))
			total_considered += int(result.get("actions_considered", 0))
			if not bool(result.get("found", false)):
				var failure_reason := str(result.get("failure_reason", "no_plan"))
				if not failure_reasons.has(failure_reason):
					failure_reasons.append(failure_reason)
				continue
			if best_result.is_empty() or _is_better_goal_plan(result, best_result):
				best_result = result
		if not best_result.is_empty():
			best_result["nodes_expanded"] = total_expanded
			best_result["actions_considered"] = total_considered
			return best_result
	return {
		"goal": null,
		"plan": [],
		"cost": 0.0,
		"found": false,
		"nodes_expanded": total_expanded,
		"actions_considered": total_considered,
		"failure_reason": "|".join(failure_reasons) if not failure_reasons.is_empty() else "no_plan",
	}

func _plan_for_goal(world_state: Dictionary, goal, actions: Array) -> Dictionary:
	var relevant_actions := _actions_for_goal(goal, actions)
	var start_key := state_key(world_state)
	var open: Array = [{
		"state": world_state.duplicate(true),
		"plan": [],
		"cost": 0.0,
		"score": _heuristic(world_state, goal),
		"key": start_key,
	}]
	var best_cost := {start_key: 0.0}
	var nodes_expanded := 0
	var actions_considered := 0
	var reached_plan_limit := false
	var pruned_open_nodes := false
	while not open.is_empty() and nodes_expanded < MAX_EXPANSIONS:
		var current: Dictionary = _heap_pop(open)
		var current_cost := float(current["cost"])
		var current_key := str(current["key"])
		if current_cost > float(best_cost.get(current_key, INF)) + 0.0001:
			continue
		var current_state: Dictionary = current["state"]
		var current_plan: Array = current["plan"]
		if goal.is_satisfied(current_state):
			return {
				"goal": goal,
				"plan": current_plan,
				"cost": current_cost,
				"found": true,
				"nodes_expanded": nodes_expanded,
				"actions_considered": actions_considered,
			}
		if current_plan.size() >= MAX_PLAN_LENGTH:
			reached_plan_limit = true
			continue
		nodes_expanded += 1
		for action in relevant_actions:
			actions_considered += 1
			if not action.is_achievable(current_state):
				continue
			var next_state: Dictionary = action.simulate(current_state)
			var next_key := state_key(next_state)
			if next_key == current_key:
				continue
			var next_cost: float = current_cost + float(action.get_cost(current_state))
			if next_cost >= float(best_cost.get(next_key, INF)) - 0.0001:
				continue
			best_cost[next_key] = next_cost
			var next_plan := current_plan.duplicate(false)
			next_plan.append(action)
			_heap_push(open, {
				"state": next_state,
				"plan": next_plan,
				"cost": next_cost,
				"score": next_cost + _heuristic(next_state, goal),
				"key": next_key,
			})
		if open.size() > MAX_OPEN_NODES:
			pruned_open_nodes = true
			# An ascending array is also a valid min-heap.
			open.sort_custom(_node_before)
			open.resize(MAX_OPEN_NODES)
	return {
		"goal": goal,
		"plan": [],
		"cost": 0.0,
		"found": false,
		"nodes_expanded": nodes_expanded,
		"actions_considered": actions_considered,
		"failure_reason": "expansion_limit" if nodes_expanded >= MAX_EXPANSIONS else ("open_limit_pruned" if pruned_open_nodes else ("plan_length_limit" if reached_plan_limit else "no_plan")),
	}

# Open-list order: lowest score, then shorter plan, then state key.
static func _node_before(a: Dictionary, b: Dictionary) -> bool:
	if is_equal_approx(float(a["score"]), float(b["score"])):
		if a["plan"].size() == b["plan"].size():
			return str(a["key"]) < str(b["key"])
		return a["plan"].size() < b["plan"].size()
	return float(a["score"]) < float(b["score"])

static func _heap_push(heap: Array, node: Dictionary) -> void:
	heap.append(node)
	var index := heap.size() - 1
	while index > 0:
		var parent := (index - 1) >> 1
		if not _node_before(heap[index], heap[parent]):
			break
		var swap = heap[parent]
		heap[parent] = heap[index]
		heap[index] = swap
		index = parent

static func _heap_pop(heap: Array) -> Dictionary:
	var top: Dictionary = heap[0]
	var last: Dictionary = heap.pop_back()
	if heap.is_empty():
		return top
	heap[0] = last
	var index := 0
	while true:
		var smallest := index
		for child in [2 * index + 1, 2 * index + 2]:
			if child < heap.size() and _node_before(heap[child], heap[smallest]):
				smallest = child
		if smallest == index:
			break
		var swap = heap[smallest]
		heap[smallest] = heap[index]
		heap[index] = swap
		index = smallest
	return top

func _heuristic(world_state: Dictionary, goal) -> float:
	var missing := 0.0
	for fact in goal.desired_state:
		if not world_state.has(fact) or world_state[fact] != goal.desired_state[fact]:
			missing += 0.001
	return missing

func _actions_for_goal(goal, actions: Array) -> Array:
	var required: Dictionary = goal.desired_state.duplicate()
	var relevant: Array = []
	var changed := true
	while changed:
		changed = false
		for action in actions:
			if relevant.has(action):
				continue
			var contributes: bool = action.action_type == AgentCapabilities.RECOVER_RESOURCES
			for fact in action.effects:
				contributes = contributes or (required.has(fact) and required[fact] == action.effects[fact])
			if not contributes:
				continue
			relevant.append(action)
			changed = true
			for fact in action.preconditions:
				if action.preconditions[fact] == true:
					required[fact] = true
	return relevant

static func state_key(state: Dictionary) -> String:
	var keys := state.keys()
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		parts.append("%s=%s" % [str(key), str(state[key])])
	return "|".join(parts)

func _is_better_goal_plan(candidate: Dictionary, current: Dictionary) -> bool:
	var candidate_cost := float(candidate.get("cost", INF))
	var current_cost := float(current.get("cost", INF))
	if not is_equal_approx(candidate_cost, current_cost):
		return candidate_cost < current_cost
	var candidate_goal = candidate.get("goal")
	var current_goal = current.get("goal")
	return candidate_goal.goal_id() < current_goal.goal_id()
