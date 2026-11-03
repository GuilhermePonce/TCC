extends RefCounted
class_name ScenarioChecks

const COLLECTIONS := ["agents", "enemies", "villagers", "obstacles", "cages", "chests", "events"]
const ENEMY_SIZES := ["small", "medium", "large"]
const ACTIONS := ["move", "reposition", "idle", "recover_resources", "attack_melee", "attack_ranged", "attack_obstacle", "heal_ally", "heal_villager", "interact", "rescue", "open_chest", "break_cage"]

func validate_structure(definition: Dictionary, horizon: float, errors: Array[String]) -> void:
	if not definition.get("scenario_id") is String or str(definition["scenario_id"]).strip_edges().is_empty():
		errors.append("scenario_id must be a non-empty string")
	var size: Variant = definition.get("map_size")
	if not _vector(size) or float(size[0]) <= 0.0 or float(size[1]) <= 0.0:
		errors.append("map_size must contain two finite positive numbers")
	if not definition.get("objectives") is Array or definition["objectives"].is_empty():
		errors.append("objectives must be a non-empty array")
	else:
		var seen := {}
		for objective in definition["objectives"]:
			if not objective is String or seen.has(str(objective)):
				errors.append("Objectives must be unique strings")
			seen[str(objective)] = true
	if not definition.has("agents"):
		errors.append("agents must be a non-empty array")
	for collection in COLLECTIONS:
		if not definition.get(collection, []) is Array:
			errors.append("%s must be an array" % collection)
			continue
		for item in definition.get(collection, []):
			if not item is Dictionary:
				errors.append("%s entries must be objects" % collection)
			elif collection != "events":
				validate_entity(item, collection, size, errors)
	if definition.get("agents", []) is Array and definition.get("agents", []).is_empty():
		errors.append("At least one agent is required")
	if not _seed(definition.get("seed", 1)):
		errors.append("seed must be a non-negative integer representable exactly in JSON")
	# Only inspect references after the collections and entities are valid.
	if not errors.is_empty():
		return
	var ids := {}
	for collection in COLLECTIONS:
		if collection != "events":
			for item: Dictionary in definition.get(collection, []):
				ids[str(item["id"])] = true
	var cages := _index(definition.get("cages", []))
	for chest: Dictionary in definition.get("chests", []):
		if not cages.has(str(chest.get("cage_id", ""))) or not bool(cages[str(chest["cage_id"])].get("requires_key", false)):
			errors.append("Chest must reference a cage that requires a key")
		if not str(chest.get("guard_id", "")).is_empty() and not ids.has(str(chest["guard_id"])):
			errors.append("Chest guard must reference an enemy")
	for event: Dictionary in definition.get("events", []):
		if not _number(event.get("time")) or float(event["time"]) < 0.0:
			errors.append("Event time must be finite and non-negative")
		elif horizon > 0.0 and float(event["time"]) >= horizon:
			errors.append("Event must occur before the evaluation horizon")
		if str(event.get("type", "")) == "spawn_enemy" and event.get("enemy") is Dictionary:
			var enemy: Dictionary = event["enemy"]
			validate_entity(enemy, "enemies", size, errors)
			var id := str(enemy.get("id", ""))
			if ids.has(id):
				errors.append("Spawned enemy has a duplicated id: %s" % id)
			ids[id] = true
		elif str(event.get("type", "")) == "spawn_enemy":
			errors.append("spawn_enemy event must include enemy dictionary")
		else:
			errors.append("Unknown event type: %s" % str(event.get("type", "")))

func validate_entity(item: Dictionary, collection: String, size: Variant, errors: Array[String]) -> void:
	if collection == "agents" and str(item.get("role", "")) not in ["warrior", "archer", "cleric"]:
		errors.append("Unknown agent role")
	if collection == "enemies" and str(item.get("size", "small")) not in ENEMY_SIZES:
		errors.append("Unknown enemy size")
	if collection == "villagers" and str(item.get("state", "safe")) not in ["safe", "injured", "trapped", "caged", "rescued"]:
		errors.append("Unknown villager state")
	if not item.get("id") is String or str(item["id"]).strip_edges().is_empty():
		errors.append("Entity ids must be non-empty strings")
	var position: Variant = item.get("position")
	if not _vector(position):
		errors.append("position must contain two finite numbers")
	elif _vector(size) and (float(position[0]) < 0.0 or float(position[1]) < 0.0 or float(position[0]) > float(size[0]) or float(position[1]) > float(size[1])):
		errors.append("Position outside map bounds")
	for key in ["hp", "max_hp", "melee_damage", "ranged_damage", "heal_amount", "attack_damage", "rescue_min_hp"]:
		if item.has(key) and (not _integer(item[key]) or float(item[key]) < 0.0 or (key == "max_hp" and float(item[key]) <= 0.0)):
			errors.append("Invalid %s for %s" % [key, str(item.get("id", "entity"))])
	for key in ["move_speed", "attack_range", "ranged_range", "heal_range", "rescue_range", "deadline"]:
		if item.has(key) and (not _number(item[key]) or float(item[key]) < 0.0):
			errors.append("Invalid %s for %s" % [key, str(item.get("id", "entity"))])
	if item.has("break_hp") and (not _integer(item["break_hp"]) or float(item["break_hp"]) < 0.0):
		errors.append("Invalid break_hp for %s" % str(item.get("id", "entity")))
	for key in ["destructible", "destroyed", "locked", "objective_relevant", "requires_key", "opened"]:
		if item.has(key) and not item[key] is bool:
			errors.append("%s must be a boolean" % key)
	for key in ["blocked_by", "cage_id", "blocks", "villager_id", "guard_id"]:
		if item.has(key) and not item[key] is String:
			errors.append("%s must be a string" % key)
	if collection == "agents" and item.has("capabilities"):
		if not item["capabilities"] is Array:
			errors.append("capabilities must be an array")
		else:
			for action in item["capabilities"]:
				if not action is String or not ACTIONS.has(action):
					errors.append("Unknown capability: %s" % str(action))
	var default_hp := 100
	if collection == "agents":
		default_hp = int({"warrior": 120, "archer": 90, "cleric": 95}.get(str(item.get("role", "")), 100))
	elif collection == "enemies":
		default_hp = int({"small": 35, "medium": 70, "large": 130}.get(str(item.get("size", "small")), 35))
	elif collection == "obstacles":
		default_hp = 45
	if _number(item.get("hp", 0)) and _number(item.get("max_hp", default_hp)) and float(item.get("hp", 0)) > float(item.get("max_hp", default_hp)):
		errors.append("hp exceeds max_hp")
	if collection == "villagers" and str(item.get("state", "safe")) == "injured" and _number(item.get("hp", 35)) and _number(item.get("max_hp", 100)) and float(item.get("hp", 35)) >= float(item.get("max_hp", 100)):
		errors.append("Injured villager must have missing health")
	if collection == "villagers" and _number(item.get("rescue_min_hp", 0)):
		if float(item.get("rescue_min_hp", 0)) > float(item.get("max_hp", 100)):
			errors.append("rescue_min_hp exceeds max_hp")
		if float(item.get("rescue_min_hp", 0)) > 0 and str(item.get("state", "safe")) not in ["trapped", "caged"]:
			errors.append("rescue_min_hp requires a trapped or caged villager")

func validate_requirements(definition: Dictionary, horizon: float, errors: Array[String], warnings: Array[String]) -> void:
	var world := WorldState.new()
	world.configure_from_scenario(definition)
	if world.is_complete():
		warnings.append("All objectives are already completed at initialization")
	var enemies: Array = world.enemies.values().duplicate()
	var injured: Array = world.villagers.values().filter(func(item: Dictionary) -> bool: return WorldState.villager_needs_healing(item))
	for event: Dictionary in world.events:
		var future_world := WorldState.new()
		future_world.configure_from_scenario({"enemies": [event["enemy"]]})
		enemies.append_array(future_world.enemies.values())
	if world.objectives.has("defeat_enemies"):
		var health := 0.0
		for enemy: Dictionary in enemies:
			health += float(enemy["hp"])
		if not _can_supply(world, ["attack_melee", "attack_ranged"], "damage", health, horizon):
			errors.append("No living attackers with sufficient optimistic resource budget")
	if world.objectives.has("heal_villagers") or world.objectives.has("rescue_villagers"):
		var deficits := {}
		for villager: Dictionary in injured:
			var target_hp := float(villager["max_hp"]) if str(villager["state"]) in ["injured", "safe"] else float(villager.get("rescue_min_hp", 0))
			deficits[villager["id"]] = maxf(float(deficits.get(villager["id"], 0.0)), target_hp - float(villager["hp"]))
		var required := 0.0
		for deficit in deficits.values():
			required += float(deficit)
		if not _can_supply(world, ["heal_villager"], "heal_amount", required, horizon):
			errors.append("No living healers with sufficient optimistic resource budget")
	var obstacle_health := 0.0
	for obstacle: Dictionary in world.obstacles.values():
		var needed := world.objectives.has("destroy_obstacles") and bool(obstacle["objective_relevant"])
		for villager: Dictionary in world.villagers.values():
			needed = needed or (world.objectives.has("rescue_villagers") and str(villager["state"]) == "trapped" and str(villager["blocked_by"]) == str(obstacle["id"]))
		if needed and not bool(obstacle["destroyed"]):
			if not bool(obstacle["destructible"]):
				errors.append("Required obstacle is indestructible")
			obstacle_health += float(obstacle["hp"])
	if not _can_supply(world, ["attack_obstacle"], "melee_damage", obstacle_health, horizon):
		errors.append("No living obstacle breaker with sufficient optimistic resource budget")
	for villager: Dictionary in world.villagers.values():
		if not world.objectives.has("rescue_villagers") or not bool(villager["requires_rescue"]) or str(villager["state"]) == "rescued":
			continue
		if not _can_supply(world, ["rescue"], "", 1.0, horizon):
			errors.append("No living rescuer")
		if str(villager["state"]) == "trapped":
			var obstacle: Dictionary = world.obstacles.get(str(villager["blocked_by"]), {})
			if str(obstacle.get("blocks", "")) != str(villager["id"]):
				errors.append("Obstacle and villager links must be reciprocal")
		elif str(villager["state"]) == "caged":
			var cage: Dictionary = world.cages.get(str(villager["cage_id"]), {})
			if str(cage.get("villager_id", "")) != str(villager["id"]):
				errors.append("Cage and villager links must be reciprocal")
	for cage: Dictionary in world.cages.values():
		var needed := world.objectives.has("interact_cages") and bool(cage["objective_relevant"])
		for villager: Dictionary in world.villagers.values():
			needed = needed or (world.objectives.has("rescue_villagers") and str(villager["cage_id"]) == str(cage["id"]))
		if needed and bool(cage["locked"]) and not _can_supply(world, ["interact"], "", 1.0, horizon):
			errors.append("No living cage interactor")

func _can_supply(world: WorldState, actions: Array, power_key: String, required: float, horizon: float) -> bool:
	var supply := 0.0
	for actor: Dictionary in world.agents.values():
		if not bool(actor["alive"]):
			continue
		# Only an optimistic necessary bound; actual execution certifies feasibility.
		var best := 0.0
		for action in actions:
			if not world.has_capability(str(actor["id"]), str(action)):
				continue
			var key: String = ("ranged_damage" if action == "attack_ranged" else "melee_damage") if power_key == "damage" else power_key
			var power := float(actor.get(key, 1.0)) if not key.is_empty() else 1.0
			var pulses := INF
			for resource in ResourceRules.costs(actor, str(action)):
				var cost := float(ResourceRules.costs(actor, str(action))[resource])
				if cost <= 0.0:
					continue
				var rate := float(actor["%s_regen" % resource]) * float(actor["recovery_multiplier"])
				var budget := float(actor[resource]) + rate * horizon
				if horizon <= 0.0 and rate > 0.0:
					budget = INF
				pulses = minf(pulses, floor((budget + 0.000001) / cost))
			best = maxf(best, power * pulses if power > 0.0 else 0.0)
		supply += best
	return supply + 0.000001 >= required

func _index(items: Array) -> Dictionary:
	var result := {}
	for item: Dictionary in items:
		result[str(item["id"])] = item
	return result

func _vector(value: Variant) -> bool:
	return value is Array and value.size() == 2 and _number(value[0]) and _number(value[1])

func _number(value: Variant) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_FLOAT] and is_finite(float(value))

func _integer(value: Variant) -> bool:
	return _number(value) and float(value) == floor(float(value)) and absf(float(value)) <= ExperimentSeeds.MAX_SAFE_SEED

func _seed(value: Variant) -> bool:
	return _integer(value) and float(value) >= 0.0
