extends RefCounted
class_name PAL2vEvidence

const GROUP_ATTACK := "attack"
const GROUP_HEAL := "heal"
const GROUP_MOVE := "move"
const GROUP_DESTROY := "destroy"
const GROUP_OPEN_CAGE := "open_cage"
const GROUP_RESCUE := "rescue"
const GROUP_RECOVERY := "recovery"

const AGGREGATION_MAXIMUM := "maximum"
const AGGREGATION_MEAN_FAVORABLE := "mean_favorable"

static func build(action_type: String, indicators: Dictionary, aggregation: String = AGGREGATION_MAXIMUM) -> Dictionary:
	var action_group := group_for_action(action_type)
	if action_group.is_empty():
		return _error("unsupported_action_type:%s" % action_type)
	if aggregation not in [AGGREGATION_MAXIMUM, AGGREGATION_MEAN_FAVORABLE]:
		return _error("unsupported_aggregation:%s" % aggregation)

	var source_keys := _source_keys(action_group)
	# Temporal sources exist only while a related deadline is pending.
	if indicators.has("urgency") and not source_keys["favorable"].has("urgency"):
		source_keys["favorable"].append("urgency")
	if indicators.has("deadline_conflict"):
		source_keys["contrary"].append("deadline_conflict")
	var validation := _validate_sources(indicators, source_keys["favorable"] + source_keys["contrary"])
	if not bool(validation.get("ok", false)):
		return validation

	var favorable_sources := _select_sources(indicators, source_keys["favorable"])
	var contrary_sources := _select_sources(indicators, source_keys["contrary"])
	# Contrary evidence always keeps its strongest source, so one serious risk is never averaged away.
	var mu := _mean_value(favorable_sources) if aggregation == AGGREGATION_MEAN_FAVORABLE else _maximum_value(favorable_sources)
	return {
		"ok": true,
		"action_type": action_type,
		"action_group": action_group,
		"aggregation": aggregation,
		"mu": mu,
		"lambda": _maximum_value(contrary_sources),
		"favorable_sources": favorable_sources,
		"contrary_sources": contrary_sources,
	}

static func group_for_action(action_type: String) -> String:
	match action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_RANGED:
			return GROUP_ATTACK
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			return GROUP_HEAL
		AgentCapabilities.MOVE, AgentCapabilities.REPOSITION:
			return GROUP_MOVE
		AgentCapabilities.ATTACK_OBSTACLE, AgentCapabilities.BREAK_CAGE:
			return GROUP_DESTROY
		AgentCapabilities.INTERACT, AgentCapabilities.OPEN_CHEST:
			return GROUP_OPEN_CAGE
		AgentCapabilities.RESCUE:
			return GROUP_RESCUE
		AgentCapabilities.RECOVER_RESOURCES:
			return GROUP_RECOVERY
	return ""

static func _source_keys(action_group: String) -> Dictionary:
	match action_group:
		GROUP_ATTACK:
			return {"favorable": ["threat", "goal"], "contrary": ["exposure", "cost"]}
		GROUP_HEAL:
			return {"favorable": ["missing_hp"], "contrary": ["exposure", "cost"]}
		GROUP_MOVE:
			return {"favorable": ["progress", "access"], "contrary": ["exposure", "cost"]}
		GROUP_DESTROY:
			return {"favorable": ["blocking", "goal"], "contrary": ["exposure", "cost"]}
		GROUP_OPEN_CAGE:
			return {"favorable": ["blocking", "goal"], "contrary": ["exposure"]}
		GROUP_RESCUE:
			return {"favorable": ["goal"], "contrary": ["exposure"]}
		GROUP_RECOVERY:
			return {"favorable": ["resource_need"], "contrary": ["exposure"]}
	return {"favorable": [], "contrary": []}

static func _validate_sources(indicators: Dictionary, keys: Array) -> Dictionary:
	for key_value in keys:
		var key := str(key_value)
		if not indicators.has(key):
			return _error("missing_indicator:%s" % key)
		if typeof(indicators[key]) not in [TYPE_INT, TYPE_FLOAT]:
			return _error("%s_is_not_numeric" % key)
		var validation := PAL2vIndicators.validate(float(indicators[key]), key)
		if not bool(validation.get("ok", false)):
			return validation
	return {"ok": true}

static func _select_sources(indicators: Dictionary, keys: Array) -> Dictionary:
	var selected := {}
	for key_value in keys:
		var key := str(key_value)
		selected[key] = float(indicators[key])
	return selected

static func _maximum_value(values: Dictionary) -> float:
	var result := 0.0
	for value in values.values():
		result = maxf(result, float(value))
	return result

static func _mean_value(values: Dictionary) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value in values.values():
		total += float(value)
	return total / float(values.size())

static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
