extends RefCounted
class_name ActionExecutor

const ATTACK_COOLDOWN := 0.75
const RANGED_COOLDOWN := 0.9
const HEAL_COOLDOWN := 1.1
const INTERACT_COOLDOWN := 0.45
# Actors stop slightly inside their range so float error never leaves them at the boundary.
const APPROACH_FACTOR := 0.9

func execute(world: WorldState, decision: Decision, delta: float) -> Dictionary:
	var result := _base_result(decision)
	if decision == null:
		result["valid"] = false
		result["reason"] = "missing_decision"
		_set_phase(result)
		return result
	if not world.agents.has(decision.actor_id):
		result["valid"] = false
		result["reason"] = "unknown_actor"
		_set_phase(result)
		return result

	var agent: Dictionary = world.agents[decision.actor_id]
	if not bool(agent.get("alive", false)):
		result["valid"] = false
		result["reason"] = "actor_not_alive"
		_set_agent_action(world, decision.actor_id, "idle", "")
		_set_phase(result)
		return result

	if not world.has_capability(decision.actor_id, decision.action_type):
		result["valid"] = false
		result["reason"] = "missing_capability"
		_set_agent_action(world, decision.actor_id, "idle", "")
		_set_phase(result)
		return result
	if decision.action_type in [AgentCapabilities.MOVE, AgentCapabilities.REPOSITION] and not decision.target_id.is_empty() and world.get_entity(decision.target_id).is_empty():
		result["valid"] = false
		result["reason"] = "movement_target_not_found"
		_set_phase(result)
		return result

	match decision.action_type:
		AgentCapabilities.MOVE, AgentCapabilities.REPOSITION:
			_execute_move(world, decision, delta, result)
		AgentCapabilities.ATTACK_MELEE:
			_execute_attack_enemy(world, decision, delta, result, "melee_damage", "attack_range", ATTACK_COOLDOWN)
		AgentCapabilities.ATTACK_RANGED:
			_execute_attack_enemy(world, decision, delta, result, "ranged_damage", "ranged_range", RANGED_COOLDOWN)
		AgentCapabilities.ATTACK_OBSTACLE:
			_execute_attack_obstacle(world, decision, delta, result)
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			_execute_heal(world, decision, delta, result)
		AgentCapabilities.INTERACT:
			_execute_interact(world, decision, delta, result)
		AgentCapabilities.OPEN_CHEST:
			_execute_open_chest(world, decision, delta, result)
		AgentCapabilities.BREAK_CAGE:
			_execute_break_cage(world, decision, delta, result)
		AgentCapabilities.RESCUE:
			_execute_rescue(world, decision, delta, result)
		AgentCapabilities.RECOVER_RESOURCES:
			_execute_recovery(world, decision, result)
		AgentCapabilities.IDLE:
			result["completed"] = true
			result["task_completed"] = true
			result["reason"] = "idle"
		_:
			result["valid"] = false
			result["reason"] = "unknown_action"

	_set_agent_action(world, decision.actor_id, decision.action_type if result["valid"] else "idle", decision.target_id)
	_set_phase(result)
	return result

func _execute_move(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	var target_position := decision.target_position
	if decision.target_id != "":
		target_position = world.get_entity_position(decision.target_id)
	var stop_distance := maxf(float(decision.metadata.get("stop_distance", 4.0)), 0.0)
	var distance := world.move_agent_towards(decision.actor_id, target_position, stop_distance, delta)
	var remaining_distance := world.get_entity_position(decision.actor_id).distance_to(target_position)
	result["distance"] = distance
	result["completed"] = remaining_distance <= stop_distance + 0.001
	result["task_completed"] = result["completed"]
	result["reason"] = "move_completed" if bool(result["completed"]) else "moved"

func _execute_attack_enemy(
	world: WorldState,
	decision: Decision,
	delta: float,
	result: Dictionary,
	damage_key: String,
	range_key: String,
	cooldown: float
) -> void:
	if not world.enemies.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "enemy_not_found"
		return
	var enemy: Dictionary = world.enemies[decision.target_id]
	if not bool(enemy.get("alive", false)):
		result["stale"] = true
		result["reason"] = "enemy_already_resolved"
		return
	var agent: Dictionary = world.agents[decision.actor_id]
	if not _approach(world, decision, enemy.get("position", Vector2.ZERO), float(agent.get(range_key, 0.0)), delta, result, "moving_into_attack_range"):
		return
	var damage := int(agent.get(damage_key, 0))
	if not _spend_resources(world, decision, result):
		return
	var damage_result := world.damage_enemy(decision.target_id, damage)
	world.set_action_cooldown(decision.actor_id, decision.action_type, cooldown)
	result["completed"] = true
	result["amount"] = int(damage_result.get("applied", 0))
	result["defeated"] = bool(damage_result.get("defeated", false))
	result["task_completed"] = result["defeated"]
	result["reason"] = "enemy_damaged"

func _execute_attack_obstacle(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	if not world.obstacles.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "obstacle_not_found"
		return
	var obstacle: Dictionary = world.obstacles[decision.target_id]
	if bool(obstacle.get("destroyed", false)):
		result["stale"] = true
		result["reason"] = "obstacle_already_resolved"
		return
	if not bool(obstacle.get("destructible", false)):
		result["valid"] = false
		result["reason"] = "obstacle_indestructible"
		return
	var agent: Dictionary = world.agents[decision.actor_id]
	if not _approach(world, decision, obstacle.get("position", Vector2.ZERO), float(agent.get("attack_range", 32.0)), delta, result, "moving_to_obstacle"):
		return
	var damage := int(agent.get("melee_damage", 0))
	if not _spend_resources(world, decision, result):
		return
	var damage_result := world.damage_obstacle(decision.target_id, damage)
	world.set_action_cooldown(decision.actor_id, decision.action_type, ATTACK_COOLDOWN)
	result["completed"] = true
	result["amount"] = int(damage_result.get("applied", 0))
	result["destroyed"] = bool(damage_result.get("destroyed", false))
	result["task_completed"] = result["destroyed"]
	result["reason"] = "obstacle_damaged"

func _execute_heal(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	var is_villager := decision.action_type == AgentCapabilities.HEAL_VILLAGER
	var collection: Dictionary = world.villagers if is_villager else world.agents
	var kind := "villager" if is_villager else "ally"
	if not collection.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "%s_not_found" % kind
		return
	var actor: Dictionary = world.agents[decision.actor_id]
	var target: Dictionary = collection[decision.target_id]
	var eligible := WorldState.villager_needs_healing(target) if is_villager else bool(target.get("alive", false))
	if not eligible or int(target.get("hp", 0)) >= int(target.get("max_hp", 0)):
		result["stale"] = true
		result["reason"] = "%s_already_resolved" % kind
		return
	if is_villager and not WorldState.villager_accessible(target, world.obstacles, world.cages):
		result["valid"] = false
		result["reason"] = "healing_access_blocked"
		return
	if not _approach(world, decision, target.get("position", Vector2.ZERO), float(actor.get("heal_range", 0.0)), delta, result, "moving_to_%s" % kind):
		return
	if not _spend_resources(world, decision, result):
		return
	var amount := int(actor.get("heal_amount", 0))
	var healed := world.heal_villager(decision.target_id, amount) if is_villager else world.heal_agent(decision.target_id, amount)
	world.set_action_cooldown(decision.actor_id, decision.action_type, HEAL_COOLDOWN)
	result["completed"] = healed > 0
	result["amount"] = healed
	result["task_completed"] = not WorldState.villager_needs_healing(target) if is_villager else int(target.get("hp", 0)) >= int(target.get("max_hp", 0))
	result["reason"] = "%s_healed" % kind if healed > 0 else "%s_full_hp" % kind

func _execute_interact(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	if not world.cages.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "interactable_not_found"
		return
	var actor: Dictionary = world.agents[decision.actor_id]
	var cage: Dictionary = world.cages[decision.target_id]
	if not bool(cage.get("locked", true)):
		result["stale"] = true
		result["reason"] = "cage_already_unlocked"
		return
	if not WorldState.cage_accessible(cage, world.enemies):
		result["valid"] = false
		result["reason"] = "cage_guard_alive"
		return
	if not _approach(world, decision, cage.get("position", Vector2.ZERO), float(actor.get("rescue_range", 36.0)), delta, result, "moving_to_interactable"):
		return
	if not _spend_resources(world, decision, result):
		return
	if bool(cage.get("requires_key", false)) and not world.agents[decision.actor_id].get("items", []).has(decision.target_id):
		result["valid"] = false
		result["reason"] = "missing_key"
		return
	var unlocked := world.interact_cage(decision.target_id, decision.actor_id)
	world.set_action_cooldown(decision.actor_id, decision.action_type, INTERACT_COOLDOWN)
	result["completed"] = unlocked
	result["task_completed"] = unlocked
	result["reason"] = "cage_unlocked" if unlocked else "nothing_to_interact"

func _execute_rescue(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	if not world.villagers.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "villager_not_found"
		return
	var actor: Dictionary = world.agents[decision.actor_id]
	var villager: Dictionary = world.villagers[decision.target_id]
	if not world.can_rescue_villager(decision.target_id):
		result["stale"] = str(villager["state"]) in [WorldState.VILLAGER_SAFE, WorldState.VILLAGER_RESCUED]
		result["valid"] = bool(result["stale"])
		result["reason"] = "villager_already_resolved" if bool(result["stale"]) else "rescue_precondition_failed"
		return
	if not _approach(world, decision, villager.get("position", Vector2.ZERO), float(actor.get("rescue_range", 36.0)), delta, result, "moving_to_rescue"):
		return
	if not _spend_resources(world, decision, result):
		return
	var rescued := world.rescue_villager(decision.target_id)
	result["completed"] = rescued
	result["task_completed"] = rescued
	result["reason"] = "villager_rescued" if rescued else "rescue_precondition_failed"

# Moves the actor into range or waits for its cooldown; true when the action can fire now.
func _approach(world: WorldState, decision: Decision, target_position: Vector2, action_range: float, delta: float, result: Dictionary, moving_reason: String) -> bool:
	var actor_position := world.get_entity_position(decision.actor_id)
	if actor_position.distance_to(target_position) > action_range:
		result["distance"] = world.move_agent_towards(decision.actor_id, target_position, action_range * APPROACH_FACTOR, delta)
		result["completed"] = false
		result["reason"] = moving_reason
		return false
	if not world.is_action_ready(decision.actor_id, decision.action_type):
		result["completed"] = false
		result["reason"] = "cooldown"
		return false
	return true

func _set_agent_action(world: WorldState, agent_id: String, action_type: String, target_id: String) -> void:
	if not world.agents.has(agent_id):
		return
	var agent: Dictionary = world.agents[agent_id]
	agent["current_action"] = action_type
	agent["current_target"] = target_id

func _spend_resources(world: WorldState, decision: Decision, result: Dictionary) -> bool:
	if not world.spend_action_resources(decision.actor_id, decision.action_type):
		result["valid"] = false
		result["reason"] = "insufficient_resources"
		return false
	return true

func _execute_open_chest(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	if not world.chests.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "chest_not_found"
		return
	var chest: Dictionary = world.chests[decision.target_id]
	if bool(chest.get("opened", false)):
		result["stale"] = true
		result["reason"] = "chest_already_opened"
		return
	if not WorldState.cage_accessible(chest, world.enemies):
		result["valid"] = false
		result["reason"] = "chest_guard_alive"
		return
	var actor: Dictionary = world.agents[decision.actor_id]
	if not _approach(world, decision, chest.get("position", Vector2.ZERO), float(actor.get("rescue_range", 36.0)), delta, result, "moving_to_chest"):
		return
	if not _spend_resources(world, decision, result):
		return
	var opened := world.open_chest(decision.target_id, decision.actor_id)
	world.set_action_cooldown(decision.actor_id, decision.action_type, INTERACT_COOLDOWN)
	result["completed"] = opened
	result["task_completed"] = opened
	result["reason"] = "key_taken" if opened else "chest_locked"

func _execute_break_cage(world: WorldState, decision: Decision, delta: float, result: Dictionary) -> void:
	if not world.cages.has(decision.target_id):
		result["valid"] = false
		result["reason"] = "cage_not_found"
		return
	var cage: Dictionary = world.cages[decision.target_id]
	if not bool(cage.get("locked", true)):
		result["stale"] = true
		result["reason"] = "cage_already_unlocked"
		return
	if int(cage.get("break_hp", 0)) <= 0 or not WorldState.cage_accessible(cage, world.enemies):
		result["valid"] = false
		result["reason"] = "cage_not_breakable"
		return
	var actor: Dictionary = world.agents[decision.actor_id]
	if not _approach(world, decision, cage.get("position", Vector2.ZERO), float(actor.get("attack_range", 32.0)), delta, result, "moving_to_cage"):
		return
	if not _spend_resources(world, decision, result):
		return
	var damage_result := world.damage_cage(decision.target_id, int(actor.get("melee_damage", 0)))
	world.set_action_cooldown(decision.actor_id, decision.action_type, ATTACK_COOLDOWN)
	result["completed"] = true
	result["amount"] = int(damage_result.get("applied", 0))
	result["destroyed"] = bool(damage_result.get("destroyed", false))
	result["task_completed"] = result["destroyed"]
	result["reason"] = "cage_damaged"

func _execute_recovery(world: WorldState, decision: Decision, result: Dictionary) -> void:
	var snapshot := WorldSnapshot.new()
	snapshot.setup_from_world(world, decision.actor_id, false)
	var targets: Dictionary = decision.metadata.get("recovery_targets", AITaskQuery.resource_recovery_targets(snapshot, decision.actor_id))
	result["completed"] = ResourceRules.targets_met(world.agents[decision.actor_id], targets)
	result["task_completed"] = result["completed"]
	result["reason"] = "resources_recovered" if bool(result["completed"]) else "recovering_resources"

func _base_result(decision: Decision) -> Dictionary:
	return {
		"actor_id": decision.actor_id if decision != null else "",
		"action_type": decision.action_type if decision != null else "",
		"target_id": decision.target_id if decision != null else "",
		"valid": true,
		"completed": false,
		"stale": false,
		"reason": "",
		"distance": 0.0,
		"amount": 0,
		"defeated": false,
		"destroyed": false,
		"task_completed": false,
	}

# Phase of the action pulse, read back by controllers as execution feedback.
func _set_phase(result: Dictionary) -> void:
	if str(result.get("action_type", "")) == AgentCapabilities.IDLE:
		result["phase"] = "running"
	elif bool(result.get("stale", false)):
		result["phase"] = "stale"
	elif not bool(result.get("valid", false)):
		result["phase"] = "failed"
	elif bool(result.get("completed", false)):
		result["phase"] = "succeeded"
	else:
		result["phase"] = "running"
