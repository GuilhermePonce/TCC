extends RefCounted
class_name ExperimentPerturbations

# Scripted disruptions applied at the start of a decision cycle (benchmark S2: plan recovery).
const REQUIRED_FIELDS := {
	"spawn_enemy": ["entity"],
	"create_obstacle": ["entity"],
	"injure_ally": ["target_id", "hp"],
	"reduce_resource": ["target_id", "resource", "amount"],
	"action_availability": ["target_id", "action", "available"],
}
var pending: Array = []
var initial_capabilities: Dictionary = {}

func configure(definition: Dictionary) -> void:
	pending = definition.get("experiment", {}).get("perturbations", []).duplicate(true)
	initial_capabilities.clear()
	for actor: Dictionary in definition.get("agents", []):
		initial_capabilities[str(actor["id"])] = actor.get("capabilities", AgentCapabilities.for_role(str(actor["role"]))).duplicate()

# Returns the disruptions applied this cycle.
func apply_due(world: WorldState, cycle: int) -> Array:
	var applied: Array = []
	for event: Dictionary in pending:
		if bool(event.get("triggered", false)):
			continue
		if event.has("decision_cycle") and cycle < int(event["decision_cycle"]):
			continue
		if event.has("simulation_time") and world.elapsed_time + WorldState.TIME_EPSILON < float(event["simulation_time"]):
			continue
		_apply(world, event)
		event["triggered"] = true
		applied.append(event)
	return applied

func has_pending() -> bool:
	return pending.any(func(event: Dictionary) -> bool: return not bool(event.get("triggered", false)))

func _apply(world: WorldState, event: Dictionary) -> void:
	var target_id := str(event.get("target_id", ""))
	var target := world.get_entity(target_id)
	match str(event["type"]):
		"spawn_enemy":
			var enemy := world.build_enemy(event["entity"])
			world.enemies[enemy["id"]] = enemy
		"create_obstacle":
			var obstacle := world.build_obstacle(event["entity"])
			world.obstacles[obstacle["id"]] = obstacle
			var blocked := str(obstacle.get("blocks", ""))
			if world.villagers.has(blocked):
				world.villagers[blocked]["blocked_by"] = obstacle["id"]
				world.villagers[blocked]["state"] = WorldState.VILLAGER_TRAPPED
				world.villagers[blocked]["requires_rescue"] = true
		"injure_ally":
			if world.agents.has(target_id):
				target["hp"] = clampi(int(event["hp"]), 0, int(target["max_hp"]))
				target["alive"] = int(target["hp"]) > 0
		"reduce_resource":
			if world.agents.has(target_id):
				var resource := str(event["resource"])
				target[resource] -= minf(float(target[resource]), float(event["amount"]))
		"action_availability":
			if world.agents.has(target_id):
				var action := str(event["action"])
				if not bool(event["available"]):
					target["capabilities"].erase(action)
				elif initial_capabilities.get(target_id, []).has(action) and not target["capabilities"].has(action):
					target["capabilities"].append(action)

static func validate(definition: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	var ids := {}
	for event in definition.get("experiment", {}).get("perturbations", []):
		if not event is Dictionary or not event.has("id") or not REQUIRED_FIELDS.has(event.get("type")):
			errors.append("perturbation requires id and supported type")
			continue
		if ids.has(str(event["id"])):
			errors.append("duplicate perturbation id")
		ids[str(event["id"])] = true
		if not event.has("decision_cycle") and not event.has("simulation_time"):
			errors.append("perturbation requires decision_cycle or simulation_time")
		for field in REQUIRED_FIELDS[event["type"]]:
			if not event.has(field):
				errors.append("%s requires %s" % [str(event["type"]), field])
		if event["type"] in ["spawn_enemy", "create_obstacle"] and event.get("entity") is Dictionary:
			ScenarioChecks.new().validate_entity(event["entity"], "enemies" if event["type"] == "spawn_enemy" else "obstacles", definition.get("map_size"), errors)
	return errors
