extends RefCounted
class_name WorldState

const VILLAGER_SAFE := "safe"
const VILLAGER_INJURED := "injured"
const VILLAGER_TRAPPED := "trapped"
const VILLAGER_CAGED := "caged"
const VILLAGER_RESCUED := "rescued"
# Tolerance for comparing simulated time against deadlines and schedules.
const TIME_EPSILON := 0.000000001

var scenario_id: String = ""
var scenario_seed: int = 0
var elapsed_time: float = 0.0
var map_size: Vector2 = Vector2(960, 640)
var rng := RandomNumberGenerator.new()

var agents: Dictionary = {}
var enemies: Dictionary = {}
var villagers: Dictionary = {}
var obstacles: Dictionary = {}
var cages: Dictionary = {}
var chests: Dictionary = {}
var objectives: Array[String] = []
var events: Array = []
# Energy and mana spent on actions (use of resources).
var resources_spent: float = 0.0

func configure_from_scenario(definition: Dictionary) -> void:
	clear()
	scenario_id = str(definition.get("scenario_id", "scenario"))
	scenario_seed = int(definition.get("seed", 1))
	rng.seed = scenario_seed
	map_size = to_vector2(definition.get("map_size", [960, 640]))
	for objective in definition.get("objectives", []):
		objectives.append(str(objective))
	for agent_data in definition.get("agents", []):
		var agent := _build_agent(agent_data)
		agents[agent["id"]] = agent
	for enemy_data in definition.get("enemies", []):
		var enemy := build_enemy(enemy_data)
		enemies[enemy["id"]] = enemy
	for villager_data in definition.get("villagers", []):
		var villager := _build_villager(villager_data)
		villagers[villager["id"]] = villager
	for obstacle_data in definition.get("obstacles", []):
		var obstacle := build_obstacle(obstacle_data)
		obstacles[obstacle["id"]] = obstacle
	for cage_data in definition.get("cages", []):
		var cage := _build_cage(cage_data)
		cages[cage["id"]] = cage
	for chest_data in definition.get("chests", []):
		var chest := _build_chest(chest_data)
		chests[chest["id"]] = chest
	for event_data in definition.get("events", []):
		var event: Dictionary = event_data.duplicate(true)
		event["triggered"] = false
		events.append(event)

func clear() -> void:
	scenario_id = ""
	scenario_seed = 0
	elapsed_time = 0.0
	map_size = Vector2(960, 640)
	agents.clear()
	enemies.clear()
	villagers.clear()
	obstacles.clear()
	cages.clear()
	chests.clear()
	objectives.clear()
	events.clear()
	resources_spent = 0.0

func advance_time(delta: float) -> void:
	elapsed_time += delta
	_tick_agent_cooldowns(delta)
	_tick_agent_resources(delta)
	_apply_due_events()
	_advance_enemy_environment(delta)
	_tick_villager_deadlines()

func execution_order(agent_ids: Array) -> Array:
	var ordered := agent_ids.duplicate()
	for index in range(ordered.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var value = ordered[index]
		ordered[index] = ordered[other]
		ordered[other] = value
	return ordered

func has_capability(agent_id: String, action_type: String) -> bool:
	if not agents.has(agent_id):
		return false
	var capabilities: Array = agents[agent_id].get("capabilities", [])
	return capabilities.has(action_type)

func is_action_ready(agent_id: String, action_type: String) -> bool:
	if not agents.has(agent_id):
		return false
	var cooldowns: Dictionary = agents[agent_id].get("cooldowns", {})
	return float(cooldowns.get(action_type, 0.0)) <= 0.0

func set_action_cooldown(agent_id: String, action_type: String, cooldown: float) -> void:
	if not agents.has(agent_id):
		return
	var agent: Dictionary = agents[agent_id]
	var cooldowns: Dictionary = agent.get("cooldowns", {})
	cooldowns[action_type] = cooldown
	agent["cooldowns"] = cooldowns

func spend_action_resources(agent_id: String, action_type: String) -> bool:
	var actor: Dictionary = agents.get(agent_id, {})
	if actor.is_empty() or not ResourceRules.can_afford(actor, action_type):
		return false
	var spent := ResourceRules.costs(actor, action_type)
	for resource in spent:
		actor[resource] = maxf(float(actor[resource]) - float(spent[resource]), 0.0)
		resources_spent += float(spent[resource])
	return true

func move_agent_towards(agent_id: String, target_position: Vector2, stop_distance: float, delta: float) -> float:
	if not agents.has(agent_id):
		return 0.0
	var agent: Dictionary = agents[agent_id]
	if not bool(agent.get("alive", false)):
		return 0.0
	var start_position: Vector2 = agent.get("position", Vector2.ZERO)
	var to_target := target_position - start_position
	var distance := to_target.length()
	if distance <= stop_distance or distance <= 0.001:
		return 0.0
	var speed := float(agent.get("move_speed", 0.0))
	var step := minf(speed * delta, distance - stop_distance)
	var new_position := clamp_position(start_position + to_target.normalized() * step)
	agent["position"] = new_position
	return start_position.distance_to(new_position)

func damage_enemy(enemy_id: String, amount: int) -> Dictionary:
	if not enemies.has(enemy_id):
		return {"applied": 0, "defeated": false}
	var enemy: Dictionary = enemies[enemy_id]
	if not bool(enemy.get("alive", false)):
		return {"applied": 0, "defeated": false}
	var old_hp := int(enemy.get("hp", 0))
	var new_hp := maxi(old_hp - amount, 0)
	enemy["hp"] = new_hp
	enemy["alive"] = new_hp > 0
	return {"applied": old_hp - new_hp, "defeated": old_hp > 0 and new_hp == 0}

func enemy_contact_attack(enemy_id: String, agent_id: String) -> Dictionary:
	var result := {
		"source": enemy_id,
		"target": agent_id,
		"amount": 0,
		"hit": false,
		"reason": "",
	}
	if not enemies.has(enemy_id):
		result["reason"] = "enemy_not_found"
		return result
	if not agents.has(agent_id):
		result["reason"] = "agent_not_found"
		return result

	var enemy: Dictionary = enemies[enemy_id]
	if not bool(enemy.get("alive", false)):
		result["reason"] = "enemy_not_alive"
		return result
	var agent: Dictionary = agents[agent_id]
	if not bool(agent.get("alive", false)):
		result["reason"] = "agent_not_alive"
		return result
	if float(enemy.get("attack_timer", 0.0)) > 0.0:
		result["reason"] = "cooldown"
		return result

	var old_hp := int(agent.get("hp", 0))
	var new_hp := maxi(old_hp - int(enemy.get("attack_damage", 0)), 0)
	agent["hp"] = new_hp
	agent["alive"] = new_hp > 0

	enemy["attack_timer"] = 1.0

	result["amount"] = old_hp - new_hp
	result["hit"] = int(result["amount"]) > 0
	result["reason"] = "enemy_contact_attack" if bool(result["hit"]) else "no_damage"
	return result

func damage_obstacle(obstacle_id: String, amount: int) -> Dictionary:
	if not obstacles.has(obstacle_id):
		return {"applied": 0, "destroyed": false}
	var obstacle: Dictionary = obstacles[obstacle_id]
	if bool(obstacle.get("destroyed", false)) or not bool(obstacle.get("destructible", false)):
		return {"applied": 0, "destroyed": false}
	var old_hp := int(obstacle.get("hp", 0))
	var new_hp := maxi(old_hp - amount, 0)
	obstacle["hp"] = new_hp
	obstacle["destroyed"] = new_hp == 0
	return {"applied": old_hp - new_hp, "destroyed": new_hp == 0}

func heal_agent(agent_id: String, amount: int) -> int:
	if not agents.has(agent_id):
		return 0
	var agent: Dictionary = agents[agent_id]
	if not bool(agent.get("alive", false)):
		return 0
	var old_hp := int(agent.get("hp", 0))
	var max_hp := int(agent.get("max_hp", old_hp))
	var new_hp := mini(old_hp + amount, max_hp)
	agent["hp"] = new_hp
	return new_hp - old_hp

func heal_villager(villager_id: String, amount: int) -> int:
	if not villagers.has(villager_id):
		return 0
	var villager: Dictionary = villagers[villager_id]
	if not villager_needs_healing(villager) or not villager_accessible(villager, obstacles, cages):
		return 0
	var old_hp := int(villager.get("hp", 0))
	var max_hp := int(villager.get("max_hp", old_hp))
	var new_hp := mini(old_hp + amount, max_hp)
	villager["hp"] = new_hp
	if new_hp >= max_hp and str(villager.get("state", "")) == VILLAGER_INJURED:
		villager["state"] = VILLAGER_SAFE
	return new_hp - old_hp

func interact_cage(cage_id: String, actor_id: String = "") -> bool:
	if not cages.has(cage_id):
		return false
	var cage: Dictionary = cages[cage_id]
	if not bool(cage.get("locked", true)) or not cage_accessible(cage, enemies):
		return false
	if bool(cage.get("requires_key", false)):
		var items: Array = agents.get(actor_id, {}).get("items", [])
		if not items.has(cage_id):
			return false
		items.erase(cage_id)
	cage["locked"] = false
	return true

# The key for a cage goes to the actor that opens its chest.
func open_chest(chest_id: String, actor_id: String) -> bool:
	if not chests.has(chest_id) or not agents.has(actor_id):
		return false
	var chest: Dictionary = chests[chest_id]
	if bool(chest.get("opened", false)) or not cage_accessible(chest, enemies):
		return false
	chest["opened"] = true
	var items: Array = agents[actor_id].get("items", [])
	items.append(str(chest.get("cage_id", "")))
	agents[actor_id]["items"] = items
	return true

func damage_cage(cage_id: String, amount: int) -> Dictionary:
	if not cages.has(cage_id):
		return {"applied": 0, "destroyed": false}
	var cage: Dictionary = cages[cage_id]
	if not bool(cage.get("locked", true)) or int(cage.get("break_hp", 0)) <= 0 or not cage_accessible(cage, enemies):
		return {"applied": 0, "destroyed": false}
	var old_hp := int(cage.get("hp", 0))
	var new_hp := maxi(old_hp - amount, 0)
	cage["hp"] = new_hp
	if new_hp == 0:
		cage["locked"] = false
	return {"applied": old_hp - new_hp, "destroyed": new_hp == 0}

func can_rescue_villager(villager_id: String) -> bool:
	if not villagers.has(villager_id):
		return false
	var villager: Dictionary = villagers[villager_id]
	if bool(villager.get("deadline_missed", false)) or int(villager.get("hp", 0)) < int(villager.get("rescue_min_hp", 0)):
		return false
	var state := str(villager.get("state", ""))
	if state == VILLAGER_SAFE or state == VILLAGER_RESCUED:
		return false
	if state in [VILLAGER_TRAPPED, VILLAGER_CAGED]:
		return villager_accessible(villager, obstacles, cages)
	return false

static func cage_accessible(cage: Dictionary, current_enemies: Dictionary) -> bool:
	var guard_id := str(cage.get("guard_id", ""))
	return guard_id.is_empty() or (current_enemies.has(guard_id) and not bool(current_enemies[guard_id].get("alive", false)))

static func villager_accessible(villager: Dictionary, current_obstacles: Dictionary, current_cages: Dictionary) -> bool:
	match str(villager.get("state", "")):
		VILLAGER_TRAPPED:
			var obstacle_id := str(villager.get("blocked_by", ""))
			return obstacle_id.is_empty() or (current_obstacles.has(obstacle_id) and bool(current_obstacles[obstacle_id].get("destroyed", false)))
		VILLAGER_CAGED:
			var cage_id := str(villager.get("cage_id", ""))
			return current_cages.has(cage_id) and not bool(current_cages[cage_id].get("locked", true))
	return true

static func villager_needs_healing(villager: Dictionary) -> bool:
	if bool(villager.get("deadline_missed", false)):
		return false
	var state := str(villager.get("state", ""))
	var target_hp := int(villager.get("max_hp", 100)) if state == VILLAGER_INJURED else int(villager.get("rescue_min_hp", 0))
	return state in [VILLAGER_INJURED, VILLAGER_TRAPPED, VILLAGER_CAGED] and int(villager.get("hp", 0)) < target_hp

func failure_reason() -> String:
	for villager: Dictionary in villagers.values():
		if bool(villager.get("deadline_missed", false)):
			return "villager_deadline_missed:%s" % str(villager["id"])
	return ""

func _tick_villager_deadlines() -> void:
	for villager: Dictionary in villagers.values():
		var deadline := float(villager.get("deadline", 0.0))
		if deadline <= 0.0:
			continue
		villager["deadline_remaining"] = maxf(deadline - elapsed_time, 0.0)
		var resolved := str(villager["state"]) == VILLAGER_RESCUED if bool(villager["requires_rescue"]) else str(villager["state"]) in [VILLAGER_SAFE, VILLAGER_RESCUED]
		if not resolved and not bool(villager["deadline_missed"]) and elapsed_time + TIME_EPSILON >= deadline:
			villager["deadline_missed"] = true

func rescue_villager(villager_id: String) -> bool:
	if not can_rescue_villager(villager_id):
		return false
	var villager: Dictionary = villagers[villager_id]
	villager["state"] = VILLAGER_RESCUED
	return true

func get_entity(entity_id: String) -> Dictionary:
	for collection in [agents, enemies, villagers, obstacles, cages, chests]:
		if collection.has(entity_id):
			return collection[entity_id]
	return {}

func get_entity_position(entity_id: String) -> Vector2:
	return get_entity(entity_id).get("position", Vector2.ZERO)

func get_alive_enemy_count() -> int:
	var count := 0
	for enemy in enemies.values():
		if bool(enemy.get("alive", false)):
			count += 1
	return count

func is_complete() -> bool:
	return failure_reason().is_empty() and not objectives.is_empty() and objectives.all(is_objective_complete)

func is_objective_complete(objective: String) -> bool:
	for event: Dictionary in events:
		if bool(event.get("triggered", false)):
			continue
		if str(event.get("type", "")) == "spawn_enemy" and objective == "defeat_enemies":
			return false
	match objective:
		"defeat_enemies":
			return get_alive_enemy_count() == 0
		"heal_villagers":
			for villager: Dictionary in villagers.values():
				if str(villager.get("state", "")) == VILLAGER_INJURED:
					return false
		"rescue_villagers":
			for villager: Dictionary in villagers.values():
				if bool(villager.get("requires_rescue", false)) and str(villager.get("state", "")) != VILLAGER_RESCUED:
					return false
		"destroy_obstacles":
			for obstacle: Dictionary in obstacles.values():
				if bool(obstacle.get("objective_relevant", false)) and not bool(obstacle.get("destroyed", false)):
					return false
		"interact_cages":
			for cage: Dictionary in cages.values():
				if bool(cage.get("objective_relevant", false)) and bool(cage.get("locked", true)):
					return false
		_:
			return false
	return true

func clamp_position(position: Vector2) -> Vector2:
	return Vector2(clampf(position.x, 0.0, map_size.x), clampf(position.y, 0.0, map_size.y))

func _build_agent(data: Dictionary) -> Dictionary:
	var role := str(data.get("role", "adventurer"))
	var defaults := _agent_defaults(role)
	var max_hp := int(data.get("max_hp", defaults.get("max_hp", 100)))
	var hp := int(data.get("hp", max_hp))
	var capabilities: Array[String] = []
	if data.has("capabilities"):
		for action in data.get("capabilities", []):
			capabilities.append(str(action))
	else:
		capabilities = AgentCapabilities.for_role(role)
	var agent := {
		"id": str(data.get("id", role)),
		"kind": "agent",
		"role": role,
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"hp": hp,
		"max_hp": max_hp,
		"alive": hp > 0,
		"move_speed": float(data.get("move_speed", defaults.get("move_speed", 80.0))),
		"melee_damage": int(data.get("melee_damage", defaults.get("melee_damage", 0))),
		"ranged_damage": int(data.get("ranged_damage", defaults.get("ranged_damage", 0))),
		"heal_amount": int(data.get("heal_amount", defaults.get("heal_amount", 0))),
		"attack_range": float(data.get("attack_range", defaults.get("attack_range", 32.0))),
		"ranged_range": float(data.get("ranged_range", defaults.get("ranged_range", 160.0))),
		"heal_range": float(data.get("heal_range", defaults.get("heal_range", 64.0))),
		"rescue_range": float(data.get("rescue_range", defaults.get("rescue_range", 36.0))),
		"capabilities": capabilities,
		"cooldowns": {},
		"current_action": "idle",
		"current_target": "",
	}
	var resource_defaults := ResourceRules.defaults(role)
	for key in resource_defaults:
		agent[key] = float(data.get(key, resource_defaults[key]))
	for resource in ResourceRules.RESOURCE_NAMES:
		agent[resource] = float(data.get(resource, agent["max_%s" % resource]))
	if not capabilities.has(AgentCapabilities.RECOVER_RESOURCES):
		capabilities.append(AgentCapabilities.RECOVER_RESOURCES)
	return agent

func _tick_agent_resources(delta: float) -> void:
	for actor: Dictionary in agents.values():
		if not bool(actor.get("alive", false)):
			continue
		var recovering := str(actor.get("current_action", "")) == AgentCapabilities.RECOVER_RESOURCES
		var multiplier := float(actor["recovery_multiplier"]) if recovering else float(actor["passive_regen_multiplier"])
		for resource in ResourceRules.RESOURCE_NAMES:
			actor[resource] = minf(float(actor[resource]) + float(actor["%s_regen" % resource]) * multiplier * delta, float(actor["max_%s" % resource]))

func build_enemy(data: Dictionary) -> Dictionary:
	var size := str(data.get("size", "small"))
	var defaults := _enemy_defaults(size)
	var max_hp := int(data.get("max_hp", defaults.get("max_hp", 35)))
	var hp := int(data.get("hp", max_hp))
	return {
		"id": str(data.get("id", "enemy")),
		"kind": "enemy",
		"size": size,
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"hp": hp,
		"max_hp": max_hp,
		"alive": hp > 0,
		"attack_damage": int(data.get("attack_damage", defaults.get("attack_damage", 6))),
		"attack_range": float(data.get("attack_range", defaults.get("attack_range", 24.0))),
		"move_speed": float(data.get("move_speed", defaults.get("move_speed", 45.0))),
		"attack_timer": 0.0,
	}

func _build_villager(data: Dictionary) -> Dictionary:
	var state := str(data.get("state", VILLAGER_SAFE))
	var max_hp := int(data.get("max_hp", 100))
	var default_hp := 35 if state == VILLAGER_INJURED else max_hp
	return {
		"id": str(data.get("id", "villager")),
		"kind": "villager",
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"state": state,
		"hp": int(data.get("hp", default_hp)),
		"max_hp": max_hp,
		"blocked_by": str(data.get("blocked_by", "")),
		"cage_id": str(data.get("cage_id", "")),
		"requires_rescue": state == VILLAGER_TRAPPED or state == VILLAGER_CAGED,
		"rescue_min_hp": int(data.get("rescue_min_hp", 0)),
		"deadline": float(data.get("deadline", 0.0)),
		"deadline_remaining": float(data.get("deadline", 0.0)),
		"deadline_missed": false,
	}

func build_obstacle(data: Dictionary) -> Dictionary:
	var max_hp := int(data.get("max_hp", 45))
	return {
		"id": str(data.get("id", "obstacle")),
		"kind": "obstacle",
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"hp": int(data.get("hp", max_hp)),
		"max_hp": max_hp,
		"destructible": bool(data.get("destructible", true)),
		"destroyed": bool(data.get("destroyed", false)),
		"blocks": str(data.get("blocks", "")),
		"objective_relevant": bool(data.get("objective_relevant", false)),
	}

func _build_cage(data: Dictionary) -> Dictionary:
	var cage := {
		"id": str(data.get("id", "cage")),
		"kind": "cage",
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"locked": bool(data.get("locked", true)),
		"villager_id": str(data.get("villager_id", "")),
		"guard_id": str(data.get("guard_id", "")),
		"objective_relevant": bool(data.get("objective_relevant", false)),
	}
	if bool(data.get("requires_key", false)):
		cage["requires_key"] = true
		cage["break_hp"] = int(data.get("break_hp", 0))
		cage["hp"] = cage["break_hp"]
	return cage

func _build_chest(data: Dictionary) -> Dictionary:
	return {
		"id": str(data.get("id", "chest")),
		"kind": "chest",
		"position": clamp_position(to_vector2(data.get("position", [0, 0]))),
		"cage_id": str(data.get("cage_id", "")),
		"guard_id": str(data.get("guard_id", "")),
		"opened": bool(data.get("opened", false)),
	}

func _agent_defaults(role: String) -> Dictionary:
	match role:
		"warrior":
			return {"max_hp": 120, "move_speed": 88.0, "melee_damage": 18, "attack_range": 34.0, "rescue_range": 36.0}
		"archer":
			return {"max_hp": 90, "move_speed": 96.0, "ranged_damage": 14, "ranged_range": 180.0, "attack_range": 28.0, "rescue_range": 32.0}
		"cleric":
			return {"max_hp": 95, "move_speed": 84.0, "heal_amount": 24, "heal_range": 68.0, "attack_range": 28.0, "rescue_range": 34.0}
		_:
			return {"max_hp": 100, "move_speed": 80.0, "attack_range": 30.0}

func _enemy_defaults(size: String) -> Dictionary:
	match size:
		"medium":
			return {"max_hp": 70, "attack_damage": 10, "move_speed": 44.0, "attack_range": 26.0}
		"large":
			return {"max_hp": 130, "attack_damage": 18, "move_speed": 36.0, "attack_range": 30.0}
		_:
			return {"max_hp": 35, "attack_damage": 6, "move_speed": 52.0, "attack_range": 24.0}

func _tick_agent_cooldowns(delta: float) -> void:
	for id in agents.keys():
		var agent: Dictionary = agents[id]
		var cooldowns: Dictionary = agent.get("cooldowns", {})
		for action_type in cooldowns.keys():
			cooldowns[action_type] = maxf(float(cooldowns[action_type]) - delta, 0.0)
		agent["cooldowns"] = cooldowns

func _advance_enemy_environment(delta: float) -> void:
	var enemy_ids := enemies.keys()
	enemy_ids.sort()
	for enemy_id in enemy_ids:
		var enemy: Dictionary = enemies[enemy_id]
		if not bool(enemy.get("alive", false)):
			continue
		enemy["attack_timer"] = maxf(float(enemy.get("attack_timer", 0.0)) - delta, 0.0)
		var target: Dictionary = _nearest_living_agent(enemy.get("position", Vector2.ZERO))
		if target.is_empty():
			continue
		var enemy_position: Vector2 = enemy.get("position", Vector2.ZERO)
		var target_position: Vector2 = target.get("position", Vector2.ZERO)
		var distance: float = enemy_position.distance_to(target_position)
		var attack_range := float(enemy.get("attack_range", 0.0))
		if distance > attack_range:
			var step := minf(float(enemy.get("move_speed", 0.0)) * delta, distance - attack_range)
			enemy["position"] = clamp_position(enemy_position + (target_position - enemy_position).normalized() * step)
		else:
			enemy_contact_attack(str(enemy_id), str(target.get("id", "")))

func _nearest_living_agent(position: Vector2) -> Dictionary:
	var nearest: Dictionary = {}
	var nearest_distance := INF
	var agent_ids := agents.keys()
	agent_ids.sort()
	for agent_id in agent_ids:
		var agent: Dictionary = agents[agent_id]
		if not bool(agent.get("alive", false)):
			continue
		var distance := position.distance_to(agent.get("position", Vector2.ZERO))
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = agent
	return nearest

func _apply_due_events() -> void:
	for index in range(events.size()):
		var event: Dictionary = events[index]
		if bool(event.get("triggered", false)):
			continue
		if elapsed_time + TIME_EPSILON < float(event.get("time", 0.0)):
			continue
		if str(event.get("type", "")) == "spawn_enemy":
			var enemy := build_enemy(event.get("enemy", {}))
			enemies[enemy["id"]] = enemy
		event["triggered"] = true

static func to_vector2(value, fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if value is Vector2:
		return value
	if value is Array and value.size() >= 2:
		return Vector2(float(value[0]), float(value[1]))
	if value is Dictionary:
		return Vector2(float(value.get("x", 0.0)), float(value.get("y", 0.0)))
	return fallback

