extends RefCounted
class_name PAL2vIndicatorAdapter

const DEFAULT_SETTINGS := preload("res://config/pal2v_settings.tres")

static func build(
	snapshot: WorldSnapshot,
	actor_id: String,
	task_name: String,
	semantic_action_type: String,
	selected_action_type: String,
	target_id: String,
	settings: PAL2vSettings = DEFAULT_SETTINGS,
	earliest_deadline: float = INF
) -> Dictionary:
	var actor := snapshot.get_agent(actor_id)
	if actor.is_empty():
		return _error("actor_not_found:%s" % actor_id)
	if not bool(actor.get("alive", false)):
		return _error("actor_not_alive:%s" % actor_id)
	var target := snapshot.get_entity(target_id)
	if target.is_empty():
		return _error("target_not_found:%s" % target_id)

	var indicators := {}
	var actor_position: Vector2 = actor.get("position", Vector2.ZERO)
	var target_position: Vector2 = target.get("position", Vector2.ZERO)
	var stop_distance := AITaskQuery.action_range(actor, semantic_action_type)
	var built := _build_move_indicators(snapshot, actor, task_name, semantic_action_type, target, actor_position, target_position, stop_distance, indicators, settings) \
		if selected_action_type == AgentCapabilities.MOVE \
		else _build_semantic_indicators(snapshot, task_name, selected_action_type, target, actor_position, indicators, actor, settings)
	if not bool(built.get("ok", false)):
		return built

	var deadline := AITaskQuery.task_deadline(snapshot, task_name, target_id)
	var timing := AITaskQuery.deadline_margin(snapshot, actor_id, task_name, semantic_action_type, target_id)
	var duration := float(timing["duration"])
	# Temporal sources are emitted only when a deadline applies, so they never dilute averaged evidence.
	if is_finite(deadline):
		# A pending deadline supplies neutral support; estimated time pressure raises it toward one.
		indicators["urgency"] = 0.5 + 0.5 * clampf(duration / maxf(deadline - snapshot.elapsed_time, ResourceRules.EPSILON), 0.0, 1.0)
	if earliest_deadline < deadline:
		indicators["deadline_conflict"] = 0.5 + 0.5 * clampf((deadline - earliest_deadline) / maxf(deadline - snapshot.elapsed_time, ResourceRules.EPSILON), 0.0, 1.0) if is_finite(deadline) else 1.0
	return {
		"ok": true,
		"indicators": indicators,
		"action_context": {
			"deadline": deadline if is_finite(deadline) else 0.0,
			"estimated_duration_seconds": duration if is_finite(duration) else null,
			"stop_distance": stop_distance,
		},
	}

static func _build_move_indicators(
	snapshot: WorldSnapshot,
	actor: Dictionary,
	task_name: String,
	semantic_action_type: String,
	target: Dictionary,
	actor_position: Vector2,
	target_position: Vector2,
	action_range: float,
	indicators: Dictionary,
	settings: PAL2vSettings
) -> Dictionary:
	var distance := actor_position.distance_to(target_position)
	if distance <= action_range:
		return _error("move_candidate_is_already_in_range")
	if not actor.has("move_speed") or float(actor["move_speed"]) <= 0.0:
		return _error("move_requires_positive_speed")

	# Progress: share of the distance covered by the movement predicted until the next decision.
	var stop_distance := maxf(action_range - float(settings.movement_margin), 0.0)
	var available_distance := maxf(distance - stop_distance, 0.0)
	var predicted_travel := minf(float(actor["move_speed"]) * float(settings.movement_prediction_seconds), available_distance)
	var predicted_position := actor_position + (target_position - actor_position).normalized() * predicted_travel
	indicators["progress"] = clampf((distance - predicted_position.distance_to(target_position)) / maxf(distance, ResourceRules.EPSILON), 0.0, 1.0)
	# Access: favorable evidence of the action the movement enables.
	var semantic_indicators := {}
	var semantic_result := _build_semantic_indicators(snapshot, task_name, semantic_action_type, target, actor_position, semantic_indicators, actor, settings)
	if not bool(semantic_result.get("ok", false)):
		return semantic_result
	var semantic_evidence := PAL2vEvidence.build(semantic_action_type, semantic_indicators, settings.evidence_aggregation)
	if not bool(semantic_evidence.get("ok", false)):
		return semantic_evidence
	indicators["access"] = float(semantic_evidence["mu"])
	var exposure_result := _put_exposure(snapshot, predicted_position, indicators, settings)
	if not bool(exposure_result.get("ok", false)):
		return exposure_result
	# Cost of the enabled action on arrival, after passive regeneration during the trip.
	var arrival_actor := AITaskQuery.projected_actor(snapshot, str(actor["id"]), str(target["id"]), semantic_action_type)
	indicators["cost"] = ResourceRules.relative_cost(arrival_actor, semantic_action_type, settings.cost_basis)
	return {"ok": true}

static func _build_semantic_indicators(
	snapshot: WorldSnapshot,
	task_name: String,
	action_type: String,
	target: Dictionary,
	actor_position: Vector2,
	indicators: Dictionary,
	actor: Dictionary,
	settings: PAL2vSettings
) -> Dictionary:
	var exposure_result := _put_exposure(snapshot, actor_position, indicators, settings)
	if not bool(exposure_result.get("ok", false)):
		return exposure_result

	match action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_RANGED:
			if not target.has("attack_damage"):
				return _error("attack_target_missing_attack_damage")
			var threat_result := _put_normalized(indicators, "threat", float(target["attack_damage"]), float(settings.reference_enemy_damage))
			if not bool(threat_result.get("ok", false)):
				return threat_result
			indicators["goal"] = _binary(snapshot.objectives.has("defeat_enemies"))
			indicators["cost"] = ResourceRules.relative_cost(actor, action_type, settings.cost_basis)
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			if not target.has("hp") or not target.has("max_hp"):
				return _error("heal_target_missing_health")
			var health_result := PAL2vIndicators.missing_health(float(target["hp"]), float(target["max_hp"]))
			if not bool(health_result.get("ok", false)):
				return health_result
			indicators["missing_hp"] = float(health_result["value"])
			indicators["cost"] = ResourceRules.relative_cost(actor, action_type, settings.cost_basis)
		AgentCapabilities.BREAK_CAGE, AgentCapabilities.OPEN_CHEST:
			var cage: Dictionary = target if action_type == AgentCapabilities.BREAK_CAGE else snapshot.cages.get(str(target.get("cage_id", "")), {})
			var cage_rescue := _cage_blocks_required_rescue(snapshot, cage)
			indicators["blocking"] = _binary(bool(cage.get("objective_relevant", false)) or cage_rescue)
			indicators["goal"] = _binary(snapshot.objectives.has("interact_cages") or (snapshot.objectives.has("rescue_villagers") and cage_rescue))
			if action_type == AgentCapabilities.BREAK_CAGE:
				indicators["cost"] = ResourceRules.relative_cost(actor, action_type, settings.cost_basis)
		AgentCapabilities.ATTACK_OBSTACLE:
			var blocks_rescue := _obstacle_blocks_required_rescue(snapshot, target)
			indicators["blocking"] = _binary(bool(target.get("objective_relevant", false)) or blocks_rescue)
			indicators["goal"] = _binary(snapshot.objectives.has("destroy_obstacles") or (snapshot.objectives.has("rescue_villagers") and blocks_rescue))
			indicators["cost"] = ResourceRules.relative_cost(actor, action_type, settings.cost_basis)
		AgentCapabilities.INTERACT:
			var cage_blocks_rescue := _cage_blocks_required_rescue(snapshot, target)
			indicators["blocking"] = _binary(bool(target.get("objective_relevant", false)) or cage_blocks_rescue)
			indicators["goal"] = _binary(snapshot.objectives.has("interact_cages") or (snapshot.objectives.has("rescue_villagers") and cage_blocks_rescue))
		AgentCapabilities.RESCUE:
			indicators["goal"] = _binary(snapshot.objectives.has("rescue_villagers") and bool(target.get("requires_rescue", false)))
		AgentCapabilities.RECOVER_RESOURCES:
			indicators["resource_need"] = ResourceRules.recovery_need(target, AITaskQuery.resource_recovery_targets(snapshot, str(target["id"])))
		_:
			return _error("unsupported_semantic_action:%s:%s" % [task_name, action_type])
	return {"ok": true}

# Exposure: damage of the strongest living enemy whose attack range reaches the position.
static func _put_exposure(snapshot: WorldSnapshot, position: Vector2, indicators: Dictionary, settings: PAL2vSettings) -> Dictionary:
	var strongest_damage := 0.0
	var enemy_ids := snapshot.enemies.keys()
	enemy_ids.sort()
	for enemy_id in enemy_ids:
		var enemy: Dictionary = snapshot.enemies[enemy_id]
		if not bool(enemy.get("alive", false)):
			continue
		if not enemy.has("attack_damage") or not enemy.has("attack_range"):
			return _error("enemy_missing_combat_data:%s" % str(enemy_id))
		if enemy.get("position", Vector2.ZERO).distance_to(position) <= float(enemy["attack_range"]):
			strongest_damage = maxf(strongest_damage, float(enemy["attack_damage"]))
	return _put_normalized(indicators, "exposure", strongest_damage, float(settings.reference_enemy_damage))

static func _put_normalized(indicators: Dictionary, name: String, raw_value: float, upper_bound: float) -> Dictionary:
	var normalized := PAL2vIndicators.normalize(raw_value, 0.0, upper_bound)
	if not bool(normalized.get("ok", false)):
		return _error("%s:%s" % [name, str(normalized.get("error", "normalization_failed"))])
	indicators[name] = float(normalized["value"])
	return {"ok": true}

static func _binary(condition: bool) -> float:
	return 1.0 if condition else 0.0

static func _obstacle_blocks_required_rescue(snapshot: WorldSnapshot, obstacle: Dictionary) -> bool:
	var villager_id := str(obstacle.get("blocks", ""))
	if villager_id.is_empty() or not snapshot.villagers.has(villager_id):
		return false
	var villager: Dictionary = snapshot.villagers[villager_id]
	return bool(villager.get("requires_rescue", false)) \
		and str(villager.get("blocked_by", "")) == str(obstacle.get("id", ""))

static func _cage_blocks_required_rescue(snapshot: WorldSnapshot, cage: Dictionary) -> bool:
	var villager_id := str(cage.get("villager_id", ""))
	if villager_id.is_empty() or not snapshot.villagers.has(villager_id):
		return false
	var villager: Dictionary = snapshot.villagers[villager_id]
	return bool(villager.get("requires_rescue", false)) \
		and str(villager.get("cage_id", "")) == str(cage.get("id", ""))

static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
