extends RefCounted

var action_name: String = ""
var task_name: String = ""
var action_type: String = ""
var target_id: String = ""
var cost: float = 1.0
var preconditions: Dictionary = {}
var effects: Dictionary = {}
var semantic_action_type: String = ""
var is_movement: bool = false
var target_position: Vector2 = Vector2.ZERO
var movement_speed: float = 1.0
var stop_distance: float = 0.0
var clear_effect_prefixes: Array[String] = []
var range_fact: String = ""
var resource_actor: Dictionary = {}
var resource_costs: Dictionary = {}
var recovery_targets: Dictionary = {}
var work_key: String = ""
var work_amount: int = 0

func _init(
	p_action_name: String,
	p_task_name: String,
	p_action_type: String,
	p_target_id: String,
	p_cost: float,
	p_preconditions: Dictionary,
	p_effects: Dictionary,
	options: Dictionary = {}
) -> void:
	action_name = p_action_name
	task_name = p_task_name
	action_type = p_action_type
	target_id = p_target_id
	cost = maxf(p_cost, 0.001)
	preconditions = p_preconditions.duplicate(true)
	effects = p_effects.duplicate(true)
	semantic_action_type = str(options.get("semantic_action_type", action_type))
	is_movement = bool(options.get("is_movement", false))
	target_position = options.get("target_position", Vector2.ZERO)
	movement_speed = maxf(float(options.get("movement_speed", 1.0)), 0.001)
	stop_distance = maxf(float(options.get("stop_distance", 0.0)), 0.0)
	range_fact = str(options.get("range_fact", ""))
	resource_actor = options.get("resource_actor", {}).duplicate(true)
	resource_costs = ResourceRules.costs(resource_actor, action_type)
	recovery_targets = options.get("recovery_targets", {}).duplicate(true)
	work_key = str(options.get("work_key", ""))
	work_amount = int(options.get("work_amount", 0))
	for prefix in options.get("clear_effect_prefixes", []):
		clear_effect_prefixes.append(str(prefix))

func is_achievable(world_state: Dictionary) -> bool:
	for fact in preconditions:
		if not world_state.has(fact) or world_state[fact] != preconditions[fact]:
			return false
	if is_movement and bool(world_state.get(range_fact, false)):
		return false
	for resource in resource_costs:
		if float(world_state.get("resource_%s" % resource, 0.0)) + 0.000001 < float(resource_costs[resource]):
			return false
	if not work_key.is_empty() and int(world_state.get(work_key, 0)) <= 0:
		return false
	if action_type == AgentCapabilities.RECOVER_RESOURCES:
		return _recovery_seconds(world_state) > 0.000001
	return true

func simulate(world_state: Dictionary) -> Dictionary:
	var next_state := world_state.duplicate(true)
	var duration := get_cost(world_state)
	for resource in resource_costs:
		next_state["resource_%s" % resource] = maxf(float(next_state.get("resource_%s" % resource, 0.0)) - float(resource_costs[resource]), 0.0)
	if not work_key.is_empty():
		next_state[work_key] = maxi(int(world_state.get(work_key, 0)) - work_amount, 0)
	for prefix in clear_effect_prefixes:
		for fact in next_state.keys():
			if str(fact).begins_with(prefix):
				next_state[fact] = false
	for fact in effects:
		if work_key.is_empty() or int(next_state[work_key]) == 0:
			next_state[fact] = effects[fact]
	if is_movement:
		var from: Vector2 = world_state.get("agent_position", Vector2.ZERO)
		next_state["agent_position"] = from.move_toward(target_position, maxf(from.distance_to(target_position) - stop_distance, 0.0))
	# Resource effects model individual uses; regeneration follows simulated duration.
	for resource in ResourceRules.RESOURCE_NAMES:
		var key := "resource_%s" % resource
		var multiplier := float(resource_actor.get("recovery_multiplier", 2.0)) if action_type == AgentCapabilities.RECOVER_RESOURCES else float(resource_actor.get("passive_regen_multiplier", 1.0))
		next_state[key] = minf(float(next_state.get(key, 0.0)) + float(resource_actor.get("%s_regen" % resource, 0.0)) * multiplier * duration, float(resource_actor.get("max_%s" % resource, 0.0)))
		next_state[key] = snappedf(float(next_state[key]), 0.001)
	return next_state

func get_cost(world_state: Dictionary) -> float:
	if action_type == AgentCapabilities.RECOVER_RESOURCES:
		return maxf(_recovery_seconds(world_state), 0.001)
	if not is_movement:
		return cost
	var from_position: Vector2 = world_state.get("agent_position", Vector2.ZERO)
	var travel_distance := maxf(from_position.distance_to(target_position) - stop_distance, 0.0)
	return maxf(travel_distance / movement_speed, 0.001)

func _recovery_seconds(world_state: Dictionary) -> float:
	var duration := 0.0
	for resource in recovery_targets:
		var rate := float(resource_actor.get("%s_regen" % resource, 0.0)) * float(resource_actor.get("recovery_multiplier", 2.0))
		if rate > 0.0:
			duration = maxf(duration, (float(recovery_targets[resource]) - float(world_state.get("resource_%s" % resource, 0.0))) / rate)
	return maxf(duration, 0.0)

func sort_key() -> String:
	return "%s|%s|%s" % [task_name, target_id, action_type]
