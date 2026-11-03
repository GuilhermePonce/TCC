extends RefCounted
class_name AITaskQuery

const TASK_CATALOG := preload("res://ai/common/task_catalog.gd")

const IDLE := "Idle"
const ATTACK_ENEMY := "AttackEnemy"
const ATTACK_OBSTACLE := "AttackObstacle"
const HEAL_ALLY := "HealAlly"
const HEAL_VILLAGER := "HealVillager"
const OPEN_CAGE := "OpenCage"
const RESCUE_VILLAGER := "RescueVillager"
const DEFEATED := "Defeated"
const RECOVER_RESOURCES := "RecoverResources"
# Times a policy evaluated the critical "must recover resources?" condition (condition check frequency).
static var recovery_condition_checks: int = 0
# Key or break: only immediate feasibility lives here, never the chain that links them.
const OPEN_CHEST := "OpenChest"
const BREAK_CAGE := "BreakCage"
# Movement stops this far inside the action range so the next tick starts in range.
const MOVEMENT_MARGIN := 0.5
# Worst-case wait until the next decision cycle notices a finished step.
const DECISION_LATENCY := 0.2
const RESOURCE_CHECK_TASKS := [
	[ATTACK_ENEMY, AgentCapabilities.ATTACK_MELEE],
	[ATTACK_ENEMY, AgentCapabilities.ATTACK_RANGED],
	[ATTACK_OBSTACLE, AgentCapabilities.ATTACK_OBSTACLE],
	[HEAL_ALLY, AgentCapabilities.HEAL_ALLY],
	[HEAL_VILLAGER, AgentCapabilities.HEAL_VILLAGER],
	[OPEN_CAGE, AgentCapabilities.INTERACT],
	[RESCUE_VILLAGER, AgentCapabilities.RESCUE],
	[OPEN_CHEST, AgentCapabilities.OPEN_CHEST],
	[BREAK_CAGE, AgentCapabilities.BREAK_CAGE],
]

static func find_target(snapshot: WorldSnapshot, actor_id: String, task_name: String, action_type: String) -> String:
	var targets := find_targets(snapshot, actor_id, task_name, action_type)
	return str(targets[0]) if not targets.is_empty() else ""

static func find_targets(snapshot: WorldSnapshot, actor_id: String, task_name: String, action_type: String, require_resources: bool = true) -> Array[String]:
	var actor := snapshot.get_agent(actor_id)
	if not _has_capability(actor, action_type):
		return []
	if task_name == RECOVER_RESOURCES:
		var recovery_ids: Array[String] = []
		if recovery_available(snapshot, actor_id):
			recovery_ids.append(actor_id)
		return recovery_ids
	var collection := target_collection(snapshot, task_name)
	var ids := collection.keys()
	ids.sort()
	var candidates: Array[Dictionary] = []
	var actor_position: Vector2 = actor.get("position", Vector2.ZERO)
	var has_deadlines := has_pending_deadlines(snapshot)
	for id in ids:
		var target: Dictionary = collection[id]
		if not is_eligible(snapshot, actor_id, task_name, target):
			continue
		if require_resources and not target_affordable(snapshot, actor_id, str(id), action_type):
			continue
		candidates.append({
			"id": str(id),
			"deadline": task_deadline(snapshot, task_name, str(id)) if has_deadlines else INF,
			"duration": task_duration(snapshot, actor_id, task_name, action_type, str(id)) if has_deadlines else 0.0,
			"distance": actor_position.distance_squared_to(target.get("position", Vector2.ZERO)),
		})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["deadline"] != b["deadline"]:
			return float(a["deadline"]) < float(b["deadline"])
		if is_finite(float(a["deadline"])) and not is_equal_approx(float(a["duration"]), float(b["duration"])):
			return float(a["duration"]) < float(b["duration"])
		if is_equal_approx(float(a["distance"]), float(b["distance"])):
			return str(a["id"]) < str(b["id"])
		return float(a["distance"]) < float(b["distance"])
	)
	var result: Array[String] = []
	for candidate in candidates:
		result.append(str(candidate["id"]))
	return result

static func pending_resource_actions(snapshot: WorldSnapshot, actor_id: String) -> Array:
	var actions: Array = []
	for spec in RESOURCE_CHECK_TASKS:
		var action := str(spec[1])
		if not ResourceRules.costs(snapshot.get_agent(actor_id), action).is_empty() \
				and not find_targets(snapshot, actor_id, str(spec[0]), action, false).is_empty():
			actions.append(action)
	return actions

static func resource_recovery_targets(snapshot: WorldSnapshot, actor_id: String) -> Dictionary:
	var urgent := _urgent_resource_task(snapshot, actor_id)
	if not urgent.is_empty():
		# An absolute deadline can require acting before the normal reserve is full.
		return ResourceRules.costs(snapshot.get_agent(actor_id), str(urgent["action"]))
	return ResourceRules.recovery_targets(snapshot.get_agent(actor_id), pending_resource_actions(snapshot, actor_id))

static func recovery_available(snapshot: WorldSnapshot, actor_id: String) -> bool:
	var actor := snapshot.get_agent(actor_id)
	return _has_capability(actor, AgentCapabilities.RECOVER_RESOURCES) \
		and ResourceRules.can_recover(actor, resource_recovery_targets(snapshot, actor_id))

static func should_recover(snapshot: WorldSnapshot, actor_id: String, already_recovering: bool = false) -> bool:
	recovery_condition_checks += 1
	if not recovery_available(snapshot, actor_id):
		return false
	var urgent := _urgent_resource_task(snapshot, actor_id)
	if not urgent.is_empty():
		return not ResourceRules.can_afford(projected_actor(snapshot, actor_id, str(urgent["target"]), str(urgent["action"])), str(urgent["action"]))
	if already_recovering:
		return true
	# Work already in reach that only lacks resources is finished here, instead of walking
	# to a distant target and returning later.
	if _resource_blocked_in_range(snapshot, actor_id):
		return true
	for spec in RESOURCE_CHECK_TASKS:
		for target_id in find_targets(snapshot, actor_id, str(spec[0]), str(spec[1]), false):
			if ResourceRules.can_afford(projected_actor(snapshot, actor_id, target_id, str(spec[1])), str(spec[1])):
				return false
	return true

# In range the action is paid now; out of range it is paid on arrival, after passive regeneration.
static func target_affordable(snapshot: WorldSnapshot, actor_id: String, target_id: String, action_type: String) -> bool:
	if decision_action_type(snapshot, actor_id, target_id, action_type) != AgentCapabilities.MOVE:
		return ResourceRules.can_afford(snapshot.get_agent(actor_id), action_type)
	return ResourceRules.can_afford(projected_actor(snapshot, actor_id, target_id, action_type), action_type)

static func _resource_blocked_in_range(snapshot: WorldSnapshot, actor_id: String) -> bool:
	var actor := snapshot.get_agent(actor_id)
	for spec in RESOURCE_CHECK_TASKS:
		var action := str(spec[1])
		for target_id in find_targets(snapshot, actor_id, str(spec[0]), action, false):
			if decision_action_type(snapshot, actor_id, target_id, action) == action and not ResourceRules.can_afford(actor, action):
				return true
	return false

# Allies are healed only below this fraction of their maximum health.
static func ally_heal_limit(ally: Dictionary) -> float:
	return float(ally.get("max_hp", 0)) * float(TASK_CATALOG.policy().get("ally_heal_threshold", 1.0))

static func task_deadline(snapshot: WorldSnapshot, task_name: String, target_id: String) -> float:
	if task_name == RECOVER_RESOURCES:
		var urgent := _urgent_resource_task(snapshot, target_id)
		if not urgent.is_empty() and not ResourceRules.can_afford(snapshot.get_agent(target_id), str(urgent["action"])):
			return float(urgent["deadline"])
		return INF
	var deadline := INF
	for villager: Dictionary in snapshot.villagers.values():
		if float(villager.get("deadline", 0.0)) <= 0.0 or bool(villager.get("deadline_missed", false)) \
				or str(villager.get("state", "")) in [WorldState.VILLAGER_SAFE, WorldState.VILLAGER_RESCUED]:
			continue
		var related := false
		match task_name:
			HEAL_VILLAGER, RESCUE_VILLAGER:
				related = str(villager["id"]) == target_id
			ATTACK_OBSTACLE:
				related = str(villager.get("blocked_by", "")) == target_id
			OPEN_CAGE, BREAK_CAGE:
				related = str(villager.get("cage_id", "")) == target_id
			OPEN_CHEST:
				related = str(villager.get("cage_id", "")) == str(snapshot.chests.get(target_id, {}).get("cage_id", "-"))
			ATTACK_ENEMY:
				var cage: Dictionary = snapshot.cages.get(str(villager.get("cage_id", "")), {})
				related = bool(cage.get("locked", false)) and str(cage.get("guard_id", "")) == target_id
		if related:
			deadline = minf(deadline, float(villager["deadline"]))
	return deadline

static func earliest_deadline(snapshot: WorldSnapshot, actor_id: String) -> float:
	var urgent := _urgent_resource_task(snapshot, actor_id)
	return float(urgent["deadline"]) if not urgent.is_empty() else INF

static func has_pending_deadlines(snapshot: WorldSnapshot) -> bool:
	for villager: Dictionary in snapshot.villagers.values():
		if float(villager.get("deadline", 0.0)) > 0.0 and not bool(villager.get("deadline_missed", false)) \
				and str(villager.get("state", "")) not in [WorldState.VILLAGER_SAFE, WorldState.VILLAGER_RESCUED]:
			return true
	return false

static func _urgent_resource_task(snapshot: WorldSnapshot, actor_id: String) -> Dictionary:
	var cache_key := "urgent|%s" % actor_id
	if snapshot.task_query_cache.has(cache_key):
		return snapshot.task_query_cache[cache_key]
	if not has_pending_deadlines(snapshot):
		return {}
	var earliest := INF
	var result := {}
	for spec in RESOURCE_CHECK_TASKS:
		for target_id in find_targets(snapshot, actor_id, str(spec[0]), str(spec[1]), false):
			var deadline := task_deadline(snapshot, str(spec[0]), str(target_id))
			if deadline < earliest:
				earliest = deadline
				result = {"deadline": deadline, "action": str(spec[1]), "target": str(target_id)}
	snapshot.task_query_cache[cache_key] = result
	return result

static func travel_seconds(snapshot: WorldSnapshot, actor_id: String, target_id: String, action_type: String) -> float:
	var actor := snapshot.get_agent(actor_id)
	var distance := maxf(snapshot.get_entity_position(actor_id).distance_to(snapshot.get_entity_position(target_id)) - action_range(actor, action_type), 0.0)
	return distance / float(actor.get("move_speed", 0.0)) if float(actor.get("move_speed", 0.0)) > 0.0 else (0.0 if distance == 0.0 else INF)

static func projected_actor(snapshot: WorldSnapshot, actor_id: String, target_id: String, action_type: String) -> Dictionary:
	var actor := snapshot.get_agent(actor_id).duplicate()
	var duration := travel_seconds(snapshot, actor_id, target_id, action_type)
	for resource in ResourceRules.RESOURCE_NAMES:
		var rate := float(actor.get("%s_regen" % resource, 0.0)) * float(actor.get("passive_regen_multiplier", 1.0))
		if rate > 0.0 and is_finite(duration):
			actor[resource] = minf(float(actor.get("max_%s" % resource, 0.0)), float(actor.get(resource, 0.0)) + duration * rate)
	return actor

static func task_duration(snapshot: WorldSnapshot, actor_id: String, task_name: String, action_type: String, target_id: String) -> float:
	var key := "duration|%s|%s|%s|%s" % [actor_id, task_name, action_type, target_id]
	if snapshot.task_query_cache.has(key):
		return float(snapshot.task_query_cache[key])
	var actor := snapshot.get_agent(actor_id)
	var target := snapshot.get_entity(target_id)
	var pulses := 1
	var cooldown := 0.0
	var work := 0.0
	var amount := 1.0
	match action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_OBSTACLE, AgentCapabilities.ATTACK_RANGED, AgentCapabilities.BREAK_CAGE:
			work = float(target.get("hp", 0))
			amount = float(actor.get("ranged_damage" if action_type == AgentCapabilities.ATTACK_RANGED else "melee_damage", 0))
			cooldown = ActionExecutor.RANGED_COOLDOWN if action_type == AgentCapabilities.ATTACK_RANGED else ActionExecutor.ATTACK_COOLDOWN
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			var health_target := ally_heal_limit(target) if task_name == HEAL_ALLY else float(target.get("max_hp", 100))
			if task_name == HEAL_VILLAGER and str(target.get("state", "")) in [WorldState.VILLAGER_TRAPPED, WorldState.VILLAGER_CAGED]:
				health_target = float(target.get("rescue_min_hp", 0))
			work = maxf(health_target - float(target.get("hp", 0)), 0.0)
			amount = float(actor.get("heal_amount", 0))
			cooldown = ActionExecutor.HEAL_COOLDOWN
		AgentCapabilities.INTERACT, AgentCapabilities.OPEN_CHEST:
			cooldown = ActionExecutor.INTERACT_COOLDOWN
	if work > 0.0:
		if amount <= 0.0:
			return INF
		pulses = ceili(work / amount)
	var travel := travel_seconds(snapshot, actor_id, target_id, action_type)
	var duration := maxf(travel, float(actor.get("cooldowns", {}).get(action_type, 0.0))) + maxf(pulses - 1, 0) * cooldown + DECISION_LATENCY
	var recovery := 0.0
	var costs := ResourceRules.costs(actor, action_type)
	for resource in costs:
		var cost := float(costs[resource]) * pulses
		var rate := float(actor.get("%s_regen" % resource, 0.0))
		var deficit := maxf(cost - float(actor.get(resource, 0.0)) - duration * rate * float(actor.get("passive_regen_multiplier", 1.0)), 0.0)
		if deficit > 0.0:
			var active_rate := rate * float(actor.get("recovery_multiplier", 2.0))
			recovery = maxf(recovery, deficit / active_rate if active_rate > 0.0 else INF)
	duration += recovery
	snapshot.task_query_cache[key] = duration
	return duration

static func deadline_margin(snapshot: WorldSnapshot, actor_id: String, task_name: String, action_type: String, target_id: String) -> Dictionary:
	var deadline := task_deadline(snapshot, task_name, target_id)
	var duration := task_duration(snapshot, actor_id, task_name, action_type, target_id)
	# ponytail: serial dependency estimate, not a joint schedule; future events and enemy motion are unknown.
	for villager: Dictionary in snapshot.villagers.values():
		if float(villager.get("deadline", 0.0)) != deadline or not is_finite(deadline):
			continue
		var cage: Dictionary = snapshot.cages.get(str(villager.get("cage_id", "")), {})
		var related := (task_name == ATTACK_OBSTACLE and str(villager.get("blocked_by", "")) == target_id) \
			or (task_name == ATTACK_ENEMY and str(cage.get("guard_id", "")) == target_id) \
			or (task_name == OPEN_CAGE and str(villager.get("cage_id", "")) == target_id) \
			or (task_name == HEAL_VILLAGER and str(villager.get("id", "")) == target_id)
		if not related:
			continue
		var downstream := 0.0
		if task_name in [ATTACK_OBSTACLE, ATTACK_ENEMY] and bool(cage.get("locked", false)):
			downstream += _best_duration(snapshot, OPEN_CAGE, AgentCapabilities.INTERACT, str(cage["id"]))
		if task_name != HEAL_VILLAGER and WorldState.villager_needs_healing(villager):
			downstream += _best_duration(snapshot, HEAL_VILLAGER, AgentCapabilities.HEAL_VILLAGER, str(villager["id"]))
		if str(villager.get("state", "")) in [WorldState.VILLAGER_TRAPPED, WorldState.VILLAGER_CAGED]:
			downstream += _best_duration(snapshot, RESCUE_VILLAGER, AgentCapabilities.RESCUE, str(villager["id"]))
		duration = maxf(duration, task_duration(snapshot, actor_id, task_name, action_type, target_id) + downstream)
	return {"deadline": deadline, "duration": duration, "slack": deadline - snapshot.elapsed_time - duration}

static func _best_duration(snapshot: WorldSnapshot, task_name: String, action_type: String, target_id: String) -> float:
	var best := INF
	for actor_id in snapshot.agents:
		if _has_capability(snapshot.get_agent(actor_id), action_type):
			best = minf(best, task_duration(snapshot, actor_id, task_name, action_type, target_id))
	return best

static func get_task_status(
	snapshot: WorldSnapshot,
	actor_id: String,
	task_name: String,
	action_type: String,
	target_id: String
) -> String:
	if task_name == IDLE:
		return "idle"
	if task_name == DEFEATED:
		return "terminal"
	if task_name == RECOVER_RESOURCES:
		return "active" if recovery_available(snapshot, actor_id) else "completed"
	if not _has_capability(snapshot.get_agent(actor_id), action_type):
		return "invalid"
	var target: Dictionary = target_collection(snapshot, task_name).get(target_id, {})
	if target.is_empty():
		return "invalid"
	match task_name:
		ATTACK_ENEMY:
			if not bool(target.get("alive", false)):
				return "completed"
		ATTACK_OBSTACLE:
			if bool(target.get("destroyed", false)):
				return "completed"
		HEAL_ALLY:
			if not bool(target.get("alive", false)):
				return "invalid"
			if float(target.get("hp", 0)) >= ally_heal_limit(target):
				return "completed"
		HEAL_VILLAGER:
			if not WorldState.villager_needs_healing(target):
				return "completed"
		OPEN_CAGE, BREAK_CAGE:
			if not bool(target.get("locked", true)):
				return "completed"
		OPEN_CHEST:
			if bool(target.get("opened", false)):
				return "completed"
		RESCUE_VILLAGER:
			if str(target.get("state", "")) in [WorldState.VILLAGER_SAFE, WorldState.VILLAGER_RESCUED]:
				return "completed"
	if not ResourceRules.can_afford(snapshot.get_agent(actor_id), decision_action_type(snapshot, actor_id, target_id, action_type)):
		return "resources_unavailable"
	return "active" if is_eligible(snapshot, actor_id, task_name, target) else "invalid"

static func decision_action_type(
	snapshot: WorldSnapshot,
	actor_id: String,
	target_id: String,
	semantic_action_type: String
) -> String:
	if target_id.is_empty() or semantic_action_type == AgentCapabilities.IDLE:
		return semantic_action_type
	if semantic_action_type == AgentCapabilities.RECOVER_RESOURCES:
		return semantic_action_type
	var actor := snapshot.get_agent(actor_id)
	var distance := snapshot.get_entity_position(actor_id).distance_to(snapshot.get_entity_position(target_id))
	return semantic_action_type if distance <= action_range(actor, semantic_action_type) else AgentCapabilities.MOVE

static func move_stop_distance(actor: Dictionary, action_type: String) -> float:
	return maxf(action_range(actor, action_type) - MOVEMENT_MARGIN, 0.0)

# Decision for a task: the action itself in range, otherwise movement toward the target.
static func task_decision(snapshot: WorldSnapshot, actor_id: String, task_name: String, action_type: String, target_id: String, metadata: Dictionary = {}) -> Decision:
	var selected_action := decision_action_type(snapshot, actor_id, target_id, action_type)
	metadata = metadata.duplicate()
	if selected_action == AgentCapabilities.MOVE:
		metadata["stop_distance"] = move_stop_distance(snapshot.get_agent(actor_id), action_type)
	return Decision.new(
		selected_action,
		actor_id,
		target_id,
		snapshot.get_entity_position(target_id),
		metadata
	)

static func action_range(actor: Dictionary, action_type: String) -> float:
	match action_type:
		AgentCapabilities.ATTACK_MELEE, AgentCapabilities.ATTACK_OBSTACLE, AgentCapabilities.BREAK_CAGE:
			return float(actor.get("attack_range", 0.0))
		AgentCapabilities.ATTACK_RANGED:
			return float(actor.get("ranged_range", 0.0))
		AgentCapabilities.HEAL_ALLY, AgentCapabilities.HEAL_VILLAGER:
			return float(actor.get("heal_range", 0.0))
		AgentCapabilities.INTERACT, AgentCapabilities.RESCUE, AgentCapabilities.OPEN_CHEST:
			return float(actor.get("rescue_range", 0.0))
	return 0.0

static func _has_capability(actor: Dictionary, action_type: String) -> bool:
	var capabilities: Array = actor.get("capabilities", [])
	return bool(actor.get("alive", false)) and capabilities.has(action_type)

static func target_collection(snapshot: WorldSnapshot, task_name: String) -> Dictionary:
	match task_name:
		ATTACK_ENEMY:
			return snapshot.enemies
		ATTACK_OBSTACLE:
			return snapshot.obstacles
		HEAL_ALLY:
			return snapshot.agents
		HEAL_VILLAGER, RESCUE_VILLAGER:
			return snapshot.villagers
		OPEN_CAGE, BREAK_CAGE:
			return snapshot.cages
		OPEN_CHEST:
			return snapshot.chests
	return {}

static func _key_held(snapshot: WorldSnapshot, cage_id: String) -> bool:
	for agent: Dictionary in snapshot.agents.values():
		if agent.get("items", []).has(cage_id):
			return true
	return false

static func is_eligible(snapshot: WorldSnapshot, actor_id: String, task_name: String, target: Dictionary) -> bool:
	match task_name:
		ATTACK_ENEMY:
			return bool(target.get("alive", false))
		OPEN_CHEST:
			var chest_cage: Dictionary = snapshot.cages.get(str(target.get("cage_id", "")), {})
			return not bool(target.get("opened", false)) and bool(chest_cage.get("locked", false)) \
				and bool(chest_cage.get("requires_key", false)) and bool(chest_cage.get("objective_relevant", false)) \
				and WorldState.cage_accessible(target, snapshot.enemies) and not _key_held(snapshot, str(target.get("cage_id", "")))
		BREAK_CAGE:
			return bool(target.get("locked", true)) and bool(target.get("requires_key", false)) and int(target.get("break_hp", 0)) > 0 \
				and bool(target.get("objective_relevant", false)) and WorldState.cage_accessible(target, snapshot.enemies)
		ATTACK_OBSTACLE:
			return not bool(target.get("destroyed", false)) \
				and bool(target.get("destructible", false)) \
				and bool(target.get("objective_relevant", false))
		HEAL_ALLY:
			return str(target.get("id", "")) != actor_id \
				and bool(target.get("alive", false)) \
				and float(target.get("hp", 0)) < ally_heal_limit(target)
		HEAL_VILLAGER:
			return WorldState.villager_needs_healing(target) and WorldState.villager_accessible(target, snapshot.obstacles, snapshot.cages)
		OPEN_CAGE:
			return bool(target.get("locked", true)) and bool(target.get("objective_relevant", false)) and WorldState.cage_accessible(target, snapshot.enemies) \
				and (not bool(target.get("requires_key", false)) or snapshot.get_agent(actor_id).get("items", []).has(str(target.get("id", ""))))
		RESCUE_VILLAGER:
			return str(target.get("state", "")) in [WorldState.VILLAGER_TRAPPED, WorldState.VILLAGER_CAGED] \
				and not bool(target.get("deadline_missed", false)) \
				and int(target.get("hp", 0)) >= int(target.get("rescue_min_hp", 0)) \
				and WorldState.villager_accessible(target, snapshot.obstacles, snapshot.cages)
	return false
