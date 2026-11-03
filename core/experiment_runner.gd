extends RefCounted
class_name ExperimentRunner

# Runs one scenario with one architecture: every decision interval each living agent decides on a
# snapshot of the world, then the actions execute and the world advances one fixed step.
var world := WorldState.new()
var executor := ActionExecutor.new()
var perception := PerceptionComponent.new()
var perturbations := ExperimentPerturbations.new()
var controllers: Dictionary = {}
var current_decisions: Dictionary = {}
var decision_interval: float = 0.2
var decision_accumulator: float = 0.0
var decision_cycle: int = 0
var timeout_seconds: float = 60.0
var running: bool = false
var finished: bool = false
var summary: Dictionary = {}
var defeated_agents: Dictionary = {}
# Multidimensional evaluation (Gugliermo et al., 2024): measured per agent decision.
const CRITICAL_HEALTH_RATIO := 0.25
var _measures: Dictionary = {}
var _disruption_entities: Dictionary = {}

func load_definition(definition: Dictionary, architecture_name: String = "FSM") -> Dictionary:
	var architecture := AIControllerFactory.normalize_architecture(architecture_name)
	if architecture.is_empty():
		return {"ok": false, "validation": {"errors": ["Unknown architecture: %s" % architecture_name], "warnings": []}}
	var validation := ScenarioValidator.new().validate(definition, timeout_seconds)
	validation["errors"].append_array(ExperimentPerturbations.validate(definition))
	validation["valid"] = validation["errors"].is_empty()
	if not bool(validation["valid"]):
		return {"ok": false, "validation": validation}
	world.configure_from_scenario(definition)
	perturbations.configure(definition)
	controllers.clear()
	current_decisions.clear()
	defeated_agents.clear()
	var agent_ids := world.agents.keys()
	agent_ids.sort()
	for agent_id in agent_ids:
		var controller := AIControllerFactory.create(architecture)
		controller.initialize(str(agent_id), world)
		controllers[str(agent_id)] = controller
		current_decisions[str(agent_id)] = Decision.new(AgentCapabilities.IDLE, str(agent_id))
	# The first decision happens at time zero instead of one interval later.
	decision_accumulator = decision_interval
	decision_cycle = 0
	_measures = {"agent_decisions": 0, "decision_time_us": 0, "recovery_check_decisions": 0, "unsafe_decisions": 0, "disruption_time": -1.0, "reaction_time": -1.0}
	_disruption_entities.clear()
	running = true
	finished = false
	summary = {}
	return {"ok": true, "validation": validation}

func step(delta: float) -> Dictionary:
	if finished or not running:
		return summary
	_sync_defeated_agents()
	if decision_accumulator + WorldState.TIME_EPSILON >= decision_interval:
		_decide_all()
		decision_accumulator = maxf(decision_accumulator - decision_interval, 0.0)
	_execute_current_actions(delta)
	world.advance_time(delta)
	decision_accumulator += delta
	_sync_defeated_agents()
	_check_finish()
	return summary

func run_to_completion(max_seconds: float = 60.0, fixed_delta: float = 1.0 / 30.0) -> Dictionary:
	timeout_seconds = max_seconds
	while running and not finished:
		step(minf(fixed_delta, maxf(timeout_seconds - world.elapsed_time, 0.0)))
	return summary

func _decide_all() -> void:
	decision_cycle += 1
	for event: Dictionary in perturbations.apply_due(world, decision_cycle):
		if float(_measures["disruption_time"]) < 0.0:
			_measures["disruption_time"] = world.elapsed_time
		if event.get("entity") is Dictionary:
			_disruption_entities[str(event["entity"]["id"])] = true
	_sync_defeated_agents()
	var agent_ids := controllers.keys()
	agent_ids.sort()
	var living_ids := agent_ids.filter(func(agent_id) -> bool: return not defeated_agents.has(agent_id))
	var snapshots := perception.build_snapshots(world, living_ids)
	for agent_id in living_ids:
		var agent: Dictionary = world.agents[agent_id]
		var checks_before := AITaskQuery.recovery_condition_checks
		var started := Time.get_ticks_usec()
		current_decisions[agent_id] = controllers[agent_id].decide(snapshots[agent_id])
		_measures["decision_time_us"] += Time.get_ticks_usec() - started
		_measures["agent_decisions"] += 1
		_measures["recovery_check_decisions"] += int(AITaskQuery.recovery_condition_checks > checks_before)
		_measures["unsafe_decisions"] += int(float(agent["hp"]) <= float(agent["max_hp"]) * CRITICAL_HEALTH_RATIO)
	# Reaction: time until an agent starts acting on what the disruption created (a new enemy or obstacle).
	if not _disruption_entities.is_empty() and float(_measures["reaction_time"]) < 0.0:
		for agent_id in living_ids:
			if _disruption_entities.has(current_decisions[agent_id].target_id):
				_measures["reaction_time"] = world.elapsed_time - float(_measures["disruption_time"])
				break

func _sync_defeated_agents() -> void:
	var agent_ids := controllers.keys()
	agent_ids.sort()
	for agent_id in agent_ids:
		if defeated_agents.has(agent_id):
			continue
		var agent: Dictionary = world.agents.get(agent_id, {})
		if bool(agent.get("alive", false)):
			continue
		defeated_agents[agent_id] = true
		controllers[agent_id].on_agent_defeated(world.elapsed_time)
		current_decisions[agent_id] = Decision.new(AgentCapabilities.IDLE, str(agent_id))
		if not agent.is_empty():
			agent["current_action"] = AgentCapabilities.IDLE
			agent["current_target"] = ""

func _execute_current_actions(delta: float) -> void:
	for agent_id in world.execution_order(current_decisions.keys()):
		if defeated_agents.has(agent_id):
			continue
		var decision: Decision = current_decisions[agent_id]
		controllers[agent_id].on_action_result(decision, executor.execute(world, decision, delta))

func _check_finish() -> void:
	var rule_failure := world.failure_reason()
	if not rule_failure.is_empty():
		_finish_run(false, rule_failure)
	elif world.is_complete() and not perturbations.has_pending():
		_finish_run(true)
	elif world.elapsed_time + WorldState.TIME_EPSILON >= timeout_seconds:
		_finish_run(false, "timeout")
	elif world.agents.values().all(func(agent: Dictionary) -> bool: return not bool(agent.get("alive", false))):
		_finish_run(false, "all_agents_defeated")

func _finish_run(success: bool, failure_reason: String = "") -> void:
	running = false
	finished = true
	var decisions := maxi(int(_measures["agent_decisions"]), 1)
	summary = {
		"success": success, "failure_reason": failure_reason, "elapsed": world.elapsed_time,
		"decision_time_us_mean": float(_measures["decision_time_us"]) / decisions,
		"condition_check_frequency": float(_measures["recovery_check_decisions"]) / decisions / decision_interval,
		"unsafe_state_ratio": float(_measures["unsafe_decisions"]) / decisions,
		"resources_spent": world.resources_spent,
		"disruption_time": _measures["disruption_time"],
		"reaction_time": _measures["reaction_time"],
	}
