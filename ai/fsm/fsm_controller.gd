extends AIController
class_name FSMController

const TASK_CATALOG := preload("res://ai/common/task_catalog.gd")

var states: Dictionary = {}
var transitions: Dictionary = {}
var current_state: FSMState
var _task_states: Array[FSMState] = []

func _init() -> void:
	architecture_name = "FSM"

func initialize(p_agent_id: String, world) -> void:
	super.initialize(p_agent_id, world)
	_configure_states(world.agents.get(agent_id, {}))
	_configure_transitions()
	for state: FSMState in states.values():
		state.exit()
	current_state = states.get(FSMState.IDLE)
	current_state.enter("")

func decide(snapshot: WorldSnapshot) -> Decision:
	if current_state == null:
		return Decision.new(AgentCapabilities.IDLE, agent_id)
	var actor := snapshot.get_agent(agent_id)
	if not bool(actor.get("alive", false)):
		on_agent_defeated(snapshot.elapsed_time)
	elif current_state.state_name != FSMState.DEFEATED:
		var candidates := {}
		var deadlines := {}
		var has_deadlines := AITaskQuery.has_pending_deadlines(snapshot)
		for state in _task_states:
			var candidate_id := state.find_target(snapshot, agent_id)
			if not candidate_id.is_empty():
				candidates[state.state_name] = candidate_id
				if has_deadlines:
					deadlines[state.state_name] = AITaskQuery.task_deadline(snapshot, state.state_name, candidate_id)
		if has_deadlines:
			deadlines[FSMState.RECOVER_RESOURCES] = AITaskQuery.task_deadline(snapshot, FSMState.RECOVER_RESOURCES, agent_id)
		_evaluate_transitions({
			"current_state": current_state.state_name,
			"current_priority": current_state.priority,
			"current_deadline": AITaskQuery.task_deadline(snapshot, current_state.state_name, current_state.target_id) if has_deadlines else INF,
			"deadlines": deadlines,
			"actor_alive": true,
			"task_status": current_state.get_task_status(snapshot, agent_id),
			"candidates": candidates,
			"recover_needed": AITaskQuery.should_recover(snapshot, agent_id, current_state.state_name == FSMState.RECOVER_RESOURCES),
		})
	return current_state.decide(snapshot, agent_id)

func on_agent_defeated(_timestamp: float) -> void:
	if current_state == null or current_state.state_name == FSMState.DEFEATED:
		return
	_evaluate_transitions({
		"current_state": current_state.state_name,
		"actor_alive": false,
	})

func get_policy_graph(_snapshot: WorldSnapshot) -> Dictionary:
	var graph := {"nodes": {}, "edges": {}}
	for state_name: String in states:
		graph["nodes"][state_name] = "state"
		for transition: FSMTransition in transitions.get(state_name, []):
			graph["edges"]["%s>%s" % [state_name, transition.to_state]] = FSMTransition.Condition.keys()[transition.condition]
	return graph

func _configure_states(actor: Dictionary) -> void:
	states.clear()
	_task_states.clear()
	states[FSMState.IDLE] = FSMState.new(FSMState.IDLE, AgentCapabilities.IDLE, 0)
	states[FSMState.DEFEATED] = FSMState.new(FSMState.DEFEATED, AgentCapabilities.IDLE, 1000)
	if actor.get("capabilities", []).has(AgentCapabilities.RECOVER_RESOURCES):
		states[FSMState.RECOVER_RESOURCES] = FSMState.new(FSMState.RECOVER_RESOURCES, AgentCapabilities.RECOVER_RESOURCES, 500)
	for spec in TASK_CATALOG.get_specs(actor):
		_add_task(actor, str(spec["rule"]), str(spec["action_type"]), int(spec["priority"]))

func _add_task(actor: Dictionary, state_name: String, action_type: String, priority: int) -> void:
	var capabilities: Array = actor.get("capabilities", [])
	if not capabilities.has(action_type):
		return
	var state := FSMState.new(state_name, action_type, priority)
	states[state_name] = state
	_task_states.append(state)

func _configure_transitions() -> void:
	transitions.clear()
	for state_name: String in states:
		var outgoing: Array[FSMTransition] = []
		if state_name != FSMState.DEFEATED:
			outgoing.append(FSMTransition.new(state_name, FSMState.DEFEATED, 1000, FSMTransition.Condition.ACTOR_DEFEATED))
			if states.has(FSMState.RECOVER_RESOURCES):
				outgoing.append(FSMTransition.new(state_name, FSMState.RECOVER_RESOURCES, 500, FSMTransition.Condition.RECOVERY_NEEDED))
			for task_state in _task_states:
				outgoing.append(FSMTransition.new(state_name, task_state.state_name, task_state.priority, FSMTransition.Condition.TASK_AVAILABLE))
			if state_name != FSMState.IDLE:
				outgoing.append(FSMTransition.new(state_name, FSMState.IDLE, 0, FSMTransition.Condition.NO_TASK))
		outgoing.sort_custom(func(a: FSMTransition, b: FSMTransition) -> bool: return a.priority > b.priority)
		transitions[state_name] = outgoing

func _evaluate_transitions(context: Dictionary) -> void:
	var outgoing: Array = transitions.get(current_state.state_name, [])
	var deadlines: Dictionary = context.get("deadlines", {})
	if not deadlines.is_empty():
		outgoing = outgoing.duplicate()
		outgoing.sort_custom(func(a: FSMTransition, b: FSMTransition) -> bool:
			var left := float(deadlines.get(a.to_state, INF))
			var right := float(deadlines.get(b.to_state, INF))
			return left < right if left != right else a.priority > b.priority
		)
	for transition: FSMTransition in outgoing:
		if not transition.is_allowed(context):
			continue
		var candidates: Dictionary = context.get("candidates", {})
		if transition.to_state == FSMState.RECOVER_RESOURCES:
			candidates[FSMState.RECOVER_RESOURCES] = agent_id
		_change_state(transition.to_state, str(candidates.get(transition.to_state, "")))
		break

func _change_state(next_state_name: String, next_target_id: String) -> void:
	if next_state_name != current_state.state_name:
		current_state.exit()
		current_state = states[next_state_name]
		current_state.enter(next_target_id)
	else:
		current_state.target_id = next_target_id
