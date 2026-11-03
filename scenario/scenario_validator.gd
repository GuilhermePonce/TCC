extends RefCounted
class_name ScenarioValidator

const KNOWN_OBJECTIVES := [
	"defeat_enemies",
	"heal_villagers",
	"rescue_villagers",
	"destroy_obstacles",
	"interact_cages",
]

const KNOWN_ROLES := ["warrior", "archer", "cleric"]

func validate(definition: Dictionary, horizon_seconds: float = 0.0) -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var checks := ScenarioChecks.new()
	checks.validate_structure(definition, horizon_seconds, errors)
	if not errors.is_empty():
		return {"valid": false, "errors": errors, "warnings": warnings}

	var all_ids := {}
	for collection in ["agents", "enemies", "villagers", "obstacles", "cages"]:
		for item: Dictionary in definition.get(collection, []):
			var id := str(item["id"]).strip_edges()
			if all_ids.has(id):
				errors.append("Duplicated id: %s" % id)
			all_ids[id] = true

	_validate_objectives(definition, errors)
	_validate_agents(definition, errors, warnings)
	_validate_obstacles_and_cages(definition, errors, warnings)
	_validate_solvability(definition, errors, warnings)
	if errors.is_empty():
		checks.validate_requirements(definition, horizon_seconds, errors, warnings)

	return {"valid": errors.is_empty(), "errors": errors, "warnings": warnings}

func _validate_objectives(definition: Dictionary, errors: Array[String]) -> void:
	var objectives: Array = definition.get("objectives", [])
	for objective in objectives:
		if not KNOWN_OBJECTIVES.has(str(objective)):
			errors.append("Unknown objective: %s" % str(objective))

func _validate_agents(definition: Dictionary, errors: Array[String], warnings: Array[String]) -> void:
	var role_count := {}
	for agent in definition.get("agents", []):
		var role := str(agent.get("role", ""))
		role_count[role] = int(role_count.get(role, 0)) + 1
		_validate_resources(agent, role, errors)
	for role in KNOWN_ROLES:
		if int(role_count.get(role, 0)) != 1:
			warnings.append("Expected exactly one %s for the experimental group" % role)

func _validate_resources(agent: Dictionary, role: String, errors: Array[String]) -> void:
	var values := ResourceRules.defaults(role)
	var valid := true
	for key in values.keys() + ["energy", "mana"]:
		if not agent.has(key):
			continue
		var value = agent[key]
		if typeof(value) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(value)) or float(value) < 0.0:
			errors.append("Invalid resource value %s for %s" % [str(key), str(agent.get("id", "agent"))])
			valid = false
		else:
			values[key] = float(value)
	if not valid:
		return
	for resource in ResourceRules.RESOURCE_NAMES:
		var capacity := float(values["max_%s" % resource])
		if float(values.get(resource, capacity)) > capacity:
			errors.append("%s exceeds capacity for %s" % [resource, str(agent.get("id", "agent"))])
	if float(values["recovery_multiplier"]) < 1.0 or float(values["recovery_target_ratio"]) <= 0.0 or float(values["recovery_target_ratio"]) > 1.0:
		errors.append("Invalid recovery parameters for %s" % str(agent.get("id", "agent")))
	if float(values["passive_regen_multiplier"]) > 1.0:
		errors.append("passive_regen_multiplier must be between 0 and 1")
	var capabilities: Array = agent.get("capabilities", AgentCapabilities.for_role(role))
	for action in capabilities:
		var action_costs := ResourceRules.costs(values, str(action))
		for resource in action_costs:
			if float(action_costs[resource]) > float(values["max_%s" % resource]):
				errors.append("Cost of %s exceeds %s capacity for %s" % [str(action), resource, str(agent.get("id", "agent"))])

func _validate_obstacles_and_cages(definition: Dictionary, errors: Array[String], warnings: Array[String]) -> void:
	var villagers := _index_by_id(definition.get("villagers", []))
	var obstacles := _index_by_id(definition.get("obstacles", []))
	var cages := _index_by_id(definition.get("cages", []))
	var enemies := _index_by_id(definition.get("enemies", []))
	for obstacle in definition.get("obstacles", []):
		var blocked_id := str(obstacle.get("blocks", ""))
		if blocked_id != "" and not villagers.has(blocked_id):
			errors.append("Obstacle %s blocks unknown villager %s" % [str(obstacle.get("id", "")), blocked_id])
	for cage in definition.get("cages", []):
		var guard_id := str(cage.get("guard_id", ""))
		if not guard_id.is_empty() and not enemies.has(guard_id):
			errors.append("Cage %s references unknown guard %s" % [str(cage["id"]), guard_id])
		var villager_id := str(cage.get("villager_id", ""))
		if villager_id != "" and not villagers.has(villager_id):
			errors.append("Cage %s references unknown villager %s" % [str(cage.get("id", "")), villager_id])
	for villager_id in villagers.keys():
		var villager: Dictionary = villagers[villager_id]
		if float(villager.get("deadline", 0.0)) > 0.0:
			var required_objective := "rescue_villagers" if str(villager.get("state", "")) in ["trapped", "caged"] else "heal_villagers"
			if not definition["objectives"].has(required_objective):
				errors.append("Villager deadline requires objective %s" % required_objective)
		match str(villager.get("state", "safe")):
			"trapped":
				var obstacle_id := str(villager.get("blocked_by", ""))
				if obstacle_id == "" or not obstacles.has(obstacle_id):
					errors.append("Trapped villager %s must reference an existing obstacle" % villager_id)
			"caged":
				var cage_id := str(villager.get("cage_id", ""))
				if cage_id == "" or not cages.has(cage_id):
					errors.append("Caged villager %s must reference an existing cage" % villager_id)
	if definition.get("villagers", []).is_empty() and (definition.get("objectives", []) as Array).has("rescue_villagers"):
		warnings.append("rescue_villagers objective has no villagers")

func _validate_solvability(definition: Dictionary, errors: Array[String], warnings: Array[String]) -> void:
	var has_obstacle_breaker := false
	var has_healer := false
	var has_interactor := false
	var has_rescuer := false
	for agent in definition.get("agents", []):
		var capabilities: Array = agent.get("capabilities", AgentCapabilities.for_role(str(agent.get("role", ""))))
		has_obstacle_breaker = has_obstacle_breaker or capabilities.has(AgentCapabilities.ATTACK_OBSTACLE)
		has_healer = has_healer or capabilities.has(AgentCapabilities.HEAL_VILLAGER)
		has_interactor = has_interactor or capabilities.has(AgentCapabilities.INTERACT)
		has_rescuer = has_rescuer or capabilities.has(AgentCapabilities.RESCUE)

	var obstacles := _index_by_id(definition.get("obstacles", []))
	for villager in definition.get("villagers", []):
		if int(villager.get("hp", 100)) < int(villager.get("rescue_min_hp", 0)) and not has_healer:
			errors.append("Wounded captive exists but no agent can heal villagers")
		match str(villager.get("state", "safe")):
			"injured":
				if not has_healer:
					errors.append("Injured villager exists but no agent can heal villagers")
			"trapped":
				var obstacle: Dictionary = obstacles.get(str(villager.get("blocked_by", "")), {})
				if obstacle.is_empty():
					continue
				if not bool(obstacle.get("destroyed", false)) and not bool(obstacle.get("destructible", true)):
					errors.append("Villager %s is blocked by an indestructible obstacle" % str(villager.get("id", "")))
				if not bool(obstacle.get("destroyed", false)) and not has_obstacle_breaker:
					errors.append("Trapped villager exists but no agent can attack obstacles")
				if not has_rescuer:
					errors.append("Trapped villager exists but no agent can rescue")
			"caged":
				if not has_interactor:
					errors.append("Caged villager exists but no agent can interact")
				if not has_rescuer:
					errors.append("Caged villager exists but no agent can rescue")

	if bool(definition.get("enemies", []).is_empty()) and (definition.get("objectives", []) as Array).has("defeat_enemies"):
		warnings.append("defeat_enemies objective starts completed because there are no enemies")

func _index_by_id(items: Array) -> Dictionary:
	var index := {}
	for item: Dictionary in items:
		index[str(item["id"])] = item
	return index

