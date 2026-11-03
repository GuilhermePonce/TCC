extends AIController

const TASK_QUERY := preload("res://ai/common/task_query.gd")
const TASK_CATALOG := preload("res://ai/common/task_catalog.gd")
const GOAP_ACTION_SCRIPT := preload("res://ai/goap/goap_action.gd")
const GOAP_GOAL_SCRIPT := preload("res://ai/goap/goap_goal.gd")
const GOAP_PLANNER_SCRIPT := preload("res://ai/goap/goap_planner.gd")

var _planner = GOAP_PLANNER_SCRIPT.new()
# Active GOAP goal object, or null; defeat is tracked separately instead of a string sentinel.
var _current_goal = null
var _defeated: bool = false
var _current_plan: Array = []
var _planned_world_signature: String = ""
var _last_plan_attempt_signature: String = ""
var _has_planned_once: bool = false
var _self_completed_steps: Dictionary = {}

func _init() -> void:
	architecture_name = "GOAP"

func initialize(p_agent_id: String, world) -> void:
	super.initialize(p_agent_id, world)
	_current_goal = null
	_defeated = false
	_current_plan.clear()
	_planned_world_signature = ""
	_last_plan_attempt_signature = ""
	_has_planned_once = false
	_self_completed_steps.clear()

func decide(snapshot: WorldSnapshot) -> Decision:
	var actor := snapshot.get_agent(agent_id)
	if not bool(actor.get("alive", false)):
		on_agent_defeated(snapshot.elapsed_time)
		return Decision.new(AgentCapabilities.IDLE, agent_id)
	# Restored by a perturbation: plan again.
	_defeated = false

	var world_state := _compose_world_state(snapshot)
	var signature := _replan_signature(world_state)
	var replan_reason := ""

	while not _current_plan.is_empty():
		var step_status := _step_status(snapshot, _current_plan[0])
		if step_status == "completed":
			_complete_plan_step(signature)
			if _current_plan.is_empty():
				replan_reason = "plan_exhausted"
		elif step_status != "active":
			_invalidate_plan()
			replan_reason = "plan_invalidated"
		else:
			break

	if _current_goal != null and _current_goal.is_satisfied(world_state):
		_complete_goal()
		replan_reason = "goal_satisfied"
	if _current_goal != null and not _current_plan.is_empty() and TASK_QUERY.has_pending_deadlines(snapshot):
		var current_deadline := TASK_QUERY.task_deadline(snapshot, _current_goal.task_name, _current_goal.target_id)
		if TASK_QUERY.earliest_deadline(snapshot, agent_id) < current_deadline:
			_invalidate_plan()
			replan_reason = "earlier_deadline"

	if replan_reason.is_empty() and not _current_plan.is_empty() and signature != _planned_world_signature:
		_invalidate_plan()
		replan_reason = "world_state_changed"

	if _current_plan.is_empty():
		if replan_reason.is_empty():
			replan_reason = "initial_plan" if not _has_planned_once else "world_state_changed"
		if signature != _last_plan_attempt_signature or replan_reason != "world_state_changed":
			_attempt_plan(snapshot, world_state, signature)

	if _current_plan.is_empty():
		return Decision.new(AgentCapabilities.IDLE, agent_id)
	return _decision_for_step(snapshot, _current_plan[0])

func on_agent_defeated(_timestamp: float) -> void:
	if _defeated:
		return
	_current_goal = null
	_defeated = true
	_current_plan.clear()
	_self_completed_steps.clear()

func on_action_result(decision: Decision, result: Dictionary) -> void:
	if _current_plan.is_empty() or decision == null:
		return
	var step = _current_plan[0]
	var contributed: bool = bool(result.get("task_completed", false)) or (step.is_movement and float(result.get("distance", 0.0)) > 0.0) \
		or (not step.work_key.is_empty() and bool(result.get("completed", false)) and int(result.get("amount", 0)) > 0)
	if contributed and decision.action_type == step.action_type and decision.target_id == step.target_id:
		_self_completed_steps[_step_id(step)] = true

# Lifted domain: action schemas, goals and fact types (target ids removed), linked by preconditions and effects.
func get_policy_graph(snapshot: WorldSnapshot) -> Dictionary:
	var graph := {"nodes": {}, "edges": {}}
	var domain := _build_domain(snapshot, _compose_world_state(snapshot))
	for action in domain["actions"]:
		var action_id := "action:%s" % action.action_name
		graph["nodes"][action_id] = "action"
		for fact in action.preconditions:
			var fact_id := "fact:%s" % str(fact).get_slice(":", 0)
			graph["nodes"][fact_id] = "fact"
			graph["edges"]["%s>%s" % [fact_id, action_id]] = "pre_%s" % str(action.preconditions[fact])
		for fact in action.effects:
			var fact_id := "fact:%s" % str(fact).get_slice(":", 0)
			graph["nodes"][fact_id] = "fact"
			graph["edges"]["%s>%s" % [action_id, fact_id]] = "effect_%s" % str(action.effects[fact])
	for goal in domain["goals"]:
		var goal_id := "goal:%s" % goal.goal_name
		graph["nodes"][goal_id] = "goal"
		for fact in goal.desired_state:
			var fact_id := "fact:%s" % str(fact).get_slice(":", 0)
			graph["nodes"][fact_id] = "fact"
			graph["edges"]["%s>%s" % [goal_id, fact_id]] = "desired"
	return graph

func _attempt_plan(snapshot: WorldSnapshot, world_state: Dictionary, signature: String) -> void:
	_has_planned_once = true
	_last_plan_attempt_signature = signature
	var domain := _build_domain(snapshot, world_state)
	var result := _planner.plan(world_state, domain["goals"], domain["actions"])
	if not bool(result.get("found", false)):
		_current_plan.clear()
		_planned_world_signature = signature
		_current_goal = null
		return
	_current_goal = result["goal"]
	_current_plan = result["plan"].duplicate(false)
	_planned_world_signature = signature

func _complete_plan_step(signature: String) -> void:
	_self_completed_steps.erase(_step_id(_current_plan.pop_front()))
	_planned_world_signature = signature

func _complete_goal() -> void:
	_current_goal = null
	_current_plan.clear()
	_self_completed_steps.clear()

func _invalidate_plan() -> void:
	_current_plan.clear()
	_self_completed_steps.clear()

func _decision_for_step(snapshot: WorldSnapshot, step) -> Decision:
	var selected_action: String = step.action_type
	if not step.is_movement:
		selected_action = TASK_QUERY.decision_action_type(snapshot, agent_id, step.target_id, step.action_type)
	var metadata := {}
	if selected_action == AgentCapabilities.MOVE:
		metadata["stop_distance"] = TASK_QUERY.move_stop_distance(snapshot.get_agent(agent_id), step.semantic_action_type)
	if step.action_type == AgentCapabilities.RECOVER_RESOURCES:
		metadata["recovery_targets"] = step.recovery_targets.duplicate(true)
	return Decision.new(
		selected_action,
		agent_id,
		step.target_id,
		snapshot.get_entity_position(step.target_id),
		metadata
	)

func _build_domain(snapshot: WorldSnapshot, world_state: Dictionary) -> Dictionary:
	var actions: Array = []
	var goals: Array = []
	var actor := snapshot.get_agent(agent_id)
	var capabilities: Array = actor.get("capabilities", [])
	var attack_type := ""
	if capabilities.has(AgentCapabilities.ATTACK_MELEE):
		attack_type = AgentCapabilities.ATTACK_MELEE
	elif capabilities.has(AgentCapabilities.ATTACK_RANGED):
		attack_type = AgentCapabilities.ATTACK_RANGED

	for enemy_id in _sorted_keys(snapshot.enemies):
		var enemy: Dictionary = snapshot.enemies[enemy_id]
		if not bool(enemy.get("alive", false)) or attack_type.is_empty():
			continue
		var enemy_fact := _fact("enemy_defeated", str(enemy_id))
		_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.ATTACK_ENEMY, attack_type, str(enemy_id), {"actor_alive": true, enemy_fact: false}, {enemy_fact: true})
		goals.append(GOAP_GOAL_SCRIPT.new("DefeatEnemy", str(enemy_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.ATTACK_ENEMY), {enemy_fact: true}))

	for obstacle_id in _sorted_keys(snapshot.obstacles):
		var obstacle: Dictionary = snapshot.obstacles[obstacle_id]
		if bool(obstacle.get("destroyed", false)) or not bool(obstacle.get("destructible", false)) or not bool(obstacle.get("objective_relevant", false)) or not capabilities.has(AgentCapabilities.ATTACK_OBSTACLE):
			continue
		var obstacle_fact := _fact("obstacle_destroyed", str(obstacle_id))
		_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.ATTACK_OBSTACLE, AgentCapabilities.ATTACK_OBSTACLE, str(obstacle_id), {"actor_alive": true, obstacle_fact: false}, {obstacle_fact: true})
		goals.append(GOAP_GOAL_SCRIPT.new("DestroyObstacle", str(obstacle_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.ATTACK_OBSTACLE), {obstacle_fact: true}))

	for cage_id in _sorted_keys(snapshot.cages):
		var cage: Dictionary = snapshot.cages[cage_id]
		if not bool(cage.get("locked", true)) or not bool(cage.get("objective_relevant", false)) or not capabilities.has(AgentCapabilities.INTERACT):
			continue
		var cage_fact := _fact("cage_open", str(cage_id))
		var cage_preconditions := {"actor_alive": true, cage_fact: false}
		var guard_id := str(cage.get("guard_id", ""))
		if not guard_id.is_empty():
			cage_preconditions[_fact("enemy_defeated", guard_id)] = true
		if bool(cage.get("requires_key", false)):
			var key_fact := _fact("has_key", str(cage_id))
			var break_preconditions := cage_preconditions.duplicate()
			cage_preconditions[key_fact] = true
			if capabilities.has(AgentCapabilities.OPEN_CHEST):
				for chest_id in _sorted_keys(snapshot.chests):
					var chest: Dictionary = snapshot.chests[chest_id]
					if str(chest.get("cage_id", "")) != str(cage_id) or bool(chest.get("opened", false)):
						continue
					var chest_preconditions := {"actor_alive": true, key_fact: false}
					if not str(chest.get("guard_id", "")).is_empty():
						chest_preconditions[_fact("enemy_defeated", str(chest["guard_id"]))] = true
					_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.OPEN_CHEST, AgentCapabilities.OPEN_CHEST, str(chest_id), chest_preconditions, {key_fact: true})
			if capabilities.has(AgentCapabilities.BREAK_CAGE) and int(cage.get("break_hp", 0)) > 0:
				_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.BREAK_CAGE, AgentCapabilities.BREAK_CAGE, str(cage_id), break_preconditions, {cage_fact: true})
		_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.OPEN_CAGE, AgentCapabilities.INTERACT, str(cage_id), cage_preconditions, {cage_fact: true})
		goals.append(GOAP_GOAL_SCRIPT.new("OpenCage", str(cage_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.OPEN_CAGE), {cage_fact: true}))

	if capabilities.has(AgentCapabilities.HEAL_ALLY):
		for ally_id in _sorted_keys(snapshot.agents):
			var ally: Dictionary = snapshot.agents[ally_id]
			if str(ally_id) == agent_id or not bool(ally.get("alive", false)) or float(ally.get("hp", 0)) >= TASK_QUERY.ally_heal_limit(ally):
				continue
			var ally_fact := _fact("ally_healthy", str(ally_id))
			_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.HEAL_ALLY, AgentCapabilities.HEAL_ALLY, str(ally_id), {"actor_alive": true, ally_fact: false}, {ally_fact: true})
			goals.append(GOAP_GOAL_SCRIPT.new("HealAlly", str(ally_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.HEAL_ALLY), {ally_fact: true}))

	for villager_id in _sorted_keys(snapshot.villagers):
		var villager: Dictionary = snapshot.villagers[villager_id]
		var villager_state := str(villager.get("state", ""))
		if WorldState.villager_needs_healing(villager) and capabilities.has(AgentCapabilities.HEAL_VILLAGER):
			var healthy_fact := _fact("villager_healthy", str(villager_id))
			var heal_preconditions := _villager_access_preconditions(villager)
			heal_preconditions[healthy_fact] = false
			_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.HEAL_VILLAGER, AgentCapabilities.HEAL_VILLAGER, str(villager_id), heal_preconditions, {healthy_fact: true})
			goals.append(GOAP_GOAL_SCRIPT.new("HealVillager", str(villager_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.HEAL_VILLAGER), {healthy_fact: true}))
		if villager_state not in [WorldState.VILLAGER_TRAPPED, WorldState.VILLAGER_CAGED] or not capabilities.has(AgentCapabilities.RESCUE):
			continue
		var rescued_fact := _fact("villager_rescued", str(villager_id))
		var rescue_preconditions := _villager_access_preconditions(villager)
		rescue_preconditions[rescued_fact] = false
		if int(villager.get("rescue_min_hp", 0)) > 0:
			rescue_preconditions[_fact("villager_healthy", str(villager_id))] = true
		_append_task_actions(actions, world_state, snapshot, actor, TASK_QUERY.RESCUE_VILLAGER, AgentCapabilities.RESCUE, str(villager_id), rescue_preconditions, {rescued_fact: true})
		goals.append(GOAP_GOAL_SCRIPT.new("RescueVillager", str(villager_id), TASK_CATALOG.priority_for(actor, TASK_QUERY.RESCUE_VILLAGER), {rescued_fact: true}))

	TASK_QUERY.recovery_condition_checks += 1
	var recovery_targets := TASK_QUERY.resource_recovery_targets(snapshot, agent_id)
	if not recovery_targets.is_empty() and capabilities.has(AgentCapabilities.RECOVER_RESOURCES):
		actions.append(GOAP_ACTION_SCRIPT.new(
			TASK_QUERY.RECOVER_RESOURCES, TASK_QUERY.RECOVER_RESOURCES, AgentCapabilities.RECOVER_RESOURCES,
			agent_id, 0.001, {"actor_alive": true}, {"resources_recovered": true},
			{"resource_actor": actor, "recovery_targets": recovery_targets}
		))
		goals.append(GOAP_GOAL_SCRIPT.new(TASK_QUERY.RECOVER_RESOURCES, agent_id, 50, {"resources_recovered": true}))
	actions.sort_custom(func(a, b) -> bool: return a.sort_key() < b.sort_key())
	var goal_tasks := {"DefeatEnemy": TASK_QUERY.ATTACK_ENEMY, "DestroyObstacle": TASK_QUERY.ATTACK_OBSTACLE, "OpenCage": TASK_QUERY.OPEN_CAGE, "HealAlly": TASK_QUERY.HEAL_ALLY, "HealVillager": TASK_QUERY.HEAL_VILLAGER, "RescueVillager": TASK_QUERY.RESCUE_VILLAGER, TASK_QUERY.RECOVER_RESOURCES: TASK_QUERY.RECOVER_RESOURCES}
	var has_deadlines := TASK_QUERY.has_pending_deadlines(snapshot)
	for goal in goals:
		goal.task_name = str(goal_tasks[goal.goal_name])
		if has_deadlines:
			goal.deadline = TASK_QUERY.task_deadline(snapshot, goal.task_name, goal.target_id)
	return {"actions": actions, "goals": goals}

func _compose_world_state(snapshot: WorldSnapshot) -> Dictionary:
	var actor := snapshot.get_agent(agent_id)
	var capabilities: Array = actor.get("capabilities", [])
	var state := {"actor_alive": bool(actor.get("alive", false)), "actor_capabilities": capabilities.duplicate(), "agent_position": actor.get("position", Vector2.ZERO)}
	for resource in ResourceRules.RESOURCE_NAMES:
		state["resource_%s" % resource] = float(actor.get(resource, 0.0))
	state["resources_recovered"] = ResourceRules.targets_met(actor, TASK_QUERY.resource_recovery_targets(snapshot, agent_id))
	for collection in [snapshot.enemies, snapshot.obstacles, snapshot.agents, snapshot.villagers]:
		for id in collection:
			var entity: Dictionary = collection[id]
			state[_fact("work_damage", str(id))] = int(entity.get("hp", 0))
			state[_fact("work_heal", str(id))] = maxi(int(entity.get("max_hp", 0)) - int(entity.get("hp", 0)), 0)
	for enemy_id in _sorted_keys(snapshot.enemies):
		state[_fact("enemy_defeated", str(enemy_id))] = not bool(snapshot.enemies[enemy_id].get("alive", false))
	for obstacle_id in _sorted_keys(snapshot.obstacles):
		state[_fact("obstacle_destroyed", str(obstacle_id))] = bool(snapshot.obstacles[obstacle_id].get("destroyed", false))
	for cage_id in _sorted_keys(snapshot.cages):
		state[_fact("cage_open", str(cage_id))] = not bool(snapshot.cages[cage_id].get("locked", true))
	for villager_id in _sorted_keys(snapshot.villagers):
		var villager: Dictionary = snapshot.villagers[villager_id]
		var villager_state := str(villager.get("state", ""))
		state[_fact("villager_rescued", str(villager_id))] = villager_state in [WorldState.VILLAGER_SAFE, WorldState.VILLAGER_RESCUED]
		state[_fact("villager_healthy", str(villager_id))] = not WorldState.villager_needs_healing(villager)
		if villager_state in [WorldState.VILLAGER_TRAPPED, WorldState.VILLAGER_CAGED]:
			state[_fact("work_heal", str(villager_id))] = maxi(int(villager.get("rescue_min_hp", 0)) - int(villager.get("hp", 0)), 0)
	for cage_id in _sorted_keys(snapshot.cages):
		var cage: Dictionary = snapshot.cages[cage_id]
		if bool(cage.get("requires_key", false)):
			state[_fact("has_key", str(cage_id))] = actor.get("items", []).has(str(cage_id))
			state[_fact("work_damage", str(cage_id))] = int(cage.get("hp", 0))
	if capabilities.has(AgentCapabilities.HEAL_ALLY):
		for ally_id in _sorted_keys(snapshot.agents):
			var ally: Dictionary = snapshot.agents[ally_id]
			state[_fact("ally_healthy", str(ally_id))] = bool(ally.get("alive", false)) and float(ally.get("hp", 0)) >= TASK_QUERY.ally_heal_limit(ally)
			state[_fact("work_heal", str(ally_id))] = maxi(ceili(TASK_QUERY.ally_heal_limit(ally)) - int(ally.get("hp", 0)), 0)
	return state

func _villager_access_preconditions(villager: Dictionary) -> Dictionary:
	var conditions := {"actor_alive": true}
	if str(villager["state"]) == WorldState.VILLAGER_TRAPPED and not str(villager["blocked_by"]).is_empty():
		conditions[_fact("obstacle_destroyed", str(villager["blocked_by"]))] = true
	if str(villager["state"]) == WorldState.VILLAGER_CAGED:
		conditions[_fact("cage_open", str(villager["cage_id"]))] = true
	return conditions

func _append_task_actions(actions: Array, world_state: Dictionary, snapshot: WorldSnapshot, actor: Dictionary, task_name: String, semantic_action_type: String, target_id: String, preconditions: Dictionary, effects: Dictionary) -> void:
	var target_position := snapshot.get_entity_position(target_id)
	var action_range := TASK_QUERY.action_range(actor, semantic_action_type)
	var movement_stop_distance := TASK_QUERY.move_stop_distance(actor, semantic_action_type)
	var range_fact := _fact("in_range_%s" % task_name, target_id)
	world_state[range_fact] = snapshot.get_entity_position(agent_id).distance_to(target_position) <= action_range
	actions.append(GOAP_ACTION_SCRIPT.new(
		"MoveTo%s" % task_name, task_name, AgentCapabilities.MOVE, target_id, 0.001, preconditions, {range_fact: true},
		{"semantic_action_type": semantic_action_type, "is_movement": true, "target_position": target_position, "movement_speed": float(actor.get("move_speed", 1.0)), "stop_distance": movement_stop_distance, "clear_effect_prefixes": ["in_range_"], "resource_actor": actor, "range_fact": range_fact}
	))
	var task_preconditions := preconditions.duplicate(true)
	task_preconditions[range_fact] = true
	var options := {"semantic_action_type": semantic_action_type, "stop_distance": movement_stop_distance, "resource_actor": actor}
	var task_cost := 1.0
	match semantic_action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_OBSTACLE, AgentCapabilities.BREAK_CAGE:
			options["work_key"] = _fact("work_damage", target_id)
			options["work_amount"] = int(actor.get("melee_damage", 0))
			task_cost = ActionExecutor.ATTACK_COOLDOWN
		AgentCapabilities.ATTACK_RANGED:
			options["work_key"] = _fact("work_damage", target_id)
			options["work_amount"] = int(actor.get("ranged_damage", 0))
			task_cost = ActionExecutor.RANGED_COOLDOWN
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			options["work_key"] = _fact("work_heal", target_id)
			options["work_amount"] = int(actor.get("heal_amount", 0))
			task_cost = ActionExecutor.HEAL_COOLDOWN
		AgentCapabilities.INTERACT, AgentCapabilities.OPEN_CHEST:
			task_cost = ActionExecutor.INTERACT_COOLDOWN
		AgentCapabilities.RESCUE:
			task_cost = 0.1
	actions.append(GOAP_ACTION_SCRIPT.new(task_name, task_name, semantic_action_type, target_id, task_cost, task_preconditions, effects, options))

func _step_status(snapshot: WorldSnapshot, step) -> String:
	if step.action_type == AgentCapabilities.RECOVER_RESOURCES:
		if TASK_QUERY.resource_recovery_targets(snapshot, agent_id).is_empty():
			return "completed"
		return "completed" if ResourceRules.targets_met(snapshot.get_agent(agent_id), step.recovery_targets) else "active"
	if not step.work_key.is_empty() and bool(_self_completed_steps.get(_step_id(step), false)):
		return "completed"
	if not step.is_movement:
		return TASK_QUERY.get_task_status(snapshot, agent_id, step.task_name, step.semantic_action_type, step.target_id)
	var semantic_status := TASK_QUERY.get_task_status(snapshot, agent_id, step.task_name, step.semantic_action_type, step.target_id)
	if semantic_status != "active":
		return "invalid"
	var distance := snapshot.get_entity_position(agent_id).distance_to(snapshot.get_entity_position(step.target_id))
	var action_range := TASK_QUERY.action_range(snapshot.get_agent(agent_id), step.semantic_action_type)
	return "completed" if distance <= action_range else "active"

func _step_id(step) -> String:
	return "%s|%s|%s" % [step.action_name, step.action_type, step.target_id]

func _replan_signature(state: Dictionary) -> String:
	var filtered := {}
	for key in state:
		var name := str(key)
		if name == "agent_position" or name.begins_with("in_range_") or name.begins_with("resource") or name.begins_with("work_"):
			continue
		filtered[key] = state[key]
	return GOAP_PLANNER_SCRIPT.state_key(filtered)

func _fact(kind: String, entity_id: String) -> String:
	return "%s:%s" % [kind, entity_id]

func _sorted_keys(collection: Dictionary) -> Array:
	var keys := collection.keys()
	keys.sort()
	return keys
