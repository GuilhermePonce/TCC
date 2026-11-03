extends RefCounted
class_name ResourceRules

const RESOURCE_NAMES := ["energy", "mana"]
# Tolerance for comparing resource amounts.
const EPSILON := 0.000001

static func defaults(role: String) -> Dictionary:
	return {
		"max_energy": 100.0,
		"energy_regen": 6.0,
		"max_mana": 60.0 if role == "cleric" else 0.0,
		"mana_regen": 2.0 if role == "cleric" else 0.0,
		"melee_energy_cost": 18.0,
		"ranged_energy_cost": 12.0,
		"heal_mana_cost": 12.0,
		"interact_energy_cost": 0.0,
		"rescue_energy_cost": 0.0,
		"passive_regen_multiplier": 1.0,
		"recovery_multiplier": 2.0,
		"recovery_target_ratio": 0.6,
	}

static func costs(actor: Dictionary, action_type: String) -> Dictionary:
	match action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_OBSTACLE, AgentCapabilities.BREAK_CAGE:
			return {"energy": float(actor.get("melee_energy_cost", 0.0))}
		AgentCapabilities.ATTACK_RANGED:
			return {"energy": float(actor.get("ranged_energy_cost", 0.0))}
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			return {"mana": float(actor.get("heal_mana_cost", 0.0))}
		AgentCapabilities.INTERACT, AgentCapabilities.OPEN_CHEST:
			return {"energy": float(actor.get("interact_energy_cost", 0.0))}
		AgentCapabilities.RESCUE:
			return {"energy": float(actor.get("rescue_energy_cost", 0.0))}
	return {}

static func can_afford(actor: Dictionary, action_type: String) -> bool:
	var action_costs := costs(actor, action_type)
	for resource in action_costs:
		if float(actor.get(resource, 0.0)) + EPSILON < float(action_costs[resource]):
			return false
	return true

# basis "available" divides by the current amount; "capacity" divides by the maximum amount.
static func relative_cost(actor: Dictionary, action_type: String, basis: String = "available") -> float:
	var result := 0.0
	var action_costs := costs(actor, action_type)
	for resource in action_costs:
		var amount := float(action_costs[resource])
		if amount > 0.0:
			var reference := float(actor.get("max_%s" % resource, 0.0)) if basis == "capacity" else float(actor.get(resource, 0.0))
			result = maxf(result, amount / maxf(reference, EPSILON))
	return clampf(result, 0.0, 1.0)

static func recovery_targets(actor: Dictionary, actions: Array) -> Dictionary:
	var targets := {}
	for action in actions:
		var action_costs := costs(actor, str(action))
		for resource in action_costs:
			if float(action_costs[resource]) <= 0.0:
				continue
			if float(actor.get("%s_regen" % resource, 0.0)) <= 0.0:
				continue
			var capacity := float(actor.get("max_%s" % resource, 0.0))
			var reserve := maxf(capacity * float(actor.get("recovery_target_ratio", 0.6)), float(action_costs[resource]))
			targets[resource] = minf(capacity, maxf(float(targets.get(resource, 0.0)), reserve))
	return targets

static func targets_met(actor: Dictionary, targets: Dictionary) -> bool:
	for resource in targets:
		if float(actor.get(resource, 0.0)) + EPSILON < float(targets[resource]):
			return false
	return true

static func can_recover(actor: Dictionary, targets: Dictionary) -> bool:
	for resource in targets:
		if float(actor.get(resource, 0.0)) + EPSILON < float(targets[resource]) \
				and float(actor.get("%s_regen" % resource, 0.0)) > 0.0:
			return true
	return false

static func recovery_need(actor: Dictionary, targets: Dictionary) -> float:
	var result := 0.0
	for resource in targets:
		var capacity := float(actor.get("max_%s" % resource, 0.0))
		if capacity > 0.0 and float(actor.get(resource, 0.0)) < float(targets[resource]):
			result = maxf(result, 1.0 - float(actor.get(resource, 0.0)) / capacity)
	return clampf(result, 0.0, 1.0)
