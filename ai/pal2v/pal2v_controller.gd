extends AIController
class_name PAL2vController

var settings := preload("res://config/pal2v_settings.tres")
# PAN key used for selection: "mu_er" (with Para-Analyzer correction) or "uncorrected_mu_er" (ablation).
var score_key: String = "mu_er"
# Task and target of the last selection, kept among tied candidates to avoid needless switching.
var _last_selection_key: String = ""

func _init() -> void:
	architecture_name = "PAL2V"

func initialize(p_agent_id: String, world) -> void:
	super.initialize(p_agent_id, world)
	_last_selection_key = ""

func decide(snapshot: WorldSnapshot) -> Decision:
	var actor := snapshot.get_agent(agent_id)
	if not bool(actor.get("alive", false)):
		on_agent_defeated(snapshot.elapsed_time)
		return Decision.new(AgentCapabilities.IDLE, agent_id)
	var built := PAL2vCandidateBuilder.build(snapshot, agent_id, settings)
	var candidates: Array = built.get("candidates", [])
	if not bool(built.get("ok", false)) or candidates.is_empty():
		_last_selection_key = ""
		return Decision.new(AgentCapabilities.IDLE, agent_id)

	var selected := _select_candidate(candidates, score_key, _last_selection_key)
	_last_selection_key = _selection_key(selected)
	var action_type := str(selected["action_type"])
	var target_id := str(selected["target_id"])
	var context: Dictionary = selected["action_context"]
	var metadata := {}
	if action_type == AgentCapabilities.MOVE:
		metadata["stop_distance"] = maxf(float(context.get("stop_distance", 0.0)) - float(settings.movement_margin), 0.0)
	elif action_type == AgentCapabilities.RECOVER_RESOURCES:
		metadata["recovery_targets"] = AITaskQuery.resource_recovery_targets(snapshot, agent_id)
	return Decision.new(
		action_type,
		agent_id,
		target_id,
		snapshot.get_entity_position(target_id),
		metadata
	)

func on_agent_defeated(_timestamp: float) -> void:
	_last_selection_key = ""

# Actions map to evidence groups; each group reads favorable and contrary sources; every group feeds the selector.
func get_policy_graph(snapshot: WorldSnapshot) -> Dictionary:
	var graph := {"nodes": {}, "edges": {}}
	var selector := "selector:%s" % ("PAN" if score_key == "mu_er" else "linear_degree")
	graph["nodes"][selector] = "selector"
	for action in snapshot.get_agent(agent_id).get("capabilities", []):
		var group := PAL2vEvidence.group_for_action(str(action))
		if group.is_empty():
			continue
		var action_id := "action:%s" % str(action)
		var group_id := "group:%s" % group
		graph["nodes"][action_id] = "action"
		graph["nodes"][group_id] = "evidence_group"
		graph["edges"]["%s>%s" % [action_id, group_id]] = "grouped"
		graph["edges"]["%s>%s" % [group_id, selector]] = "scored"
		var sources := PAL2vEvidence._source_keys(group)
		for polarity in ["favorable", "contrary"]:
			for key in sources[polarity] + (["urgency"] if polarity == "favorable" else ["deadline_conflict"]):
				var source_id := "source:%s" % str(key)
				graph["nodes"][source_id] = "evidence_source"
				graph["edges"]["%s>%s" % [source_id, group_id]] = polarity
	return graph

# Highest score wins; ties go to the earliest deadline, then the shortest duration, keeping the
# previous task and target when it is still among the equals, otherwise the lexical order.
func _select_candidate(candidates: Array, key: String, preferred_selection_key: String) -> Dictionary:
	var best_score := -INF
	var tied: Array[Dictionary] = []
	var epsilon := float(settings.tie_epsilon)
	for candidate: Dictionary in candidates:
		best_score = maxf(best_score, float(candidate["pan"][key]))
	for candidate: Dictionary in candidates:
		if absf(float(candidate["pan"][key]) - best_score) <= epsilon:
			tied.append(candidate)
	tied.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if _candidate_deadline(a) != _candidate_deadline(b):
			return _candidate_deadline(a) < _candidate_deadline(b)
		if _candidate_duration(a) != _candidate_duration(b):
			return _candidate_duration(a) < _candidate_duration(b)
		return str(a["candidate_id"]) < str(b["candidate_id"])
	)
	if not preferred_selection_key.is_empty():
		for candidate in tied:
			if _candidate_deadline(candidate) == _candidate_deadline(tied[0]) and _candidate_duration(candidate) == _candidate_duration(tied[0]) and _selection_key(candidate) == preferred_selection_key:
				return candidate
	return tied[0]

func _candidate_deadline(candidate: Dictionary) -> float:
	var deadline := float(candidate.get("deadline", 0.0))
	return deadline if deadline > 0.0 else INF

func _candidate_duration(candidate: Dictionary) -> float:
	var duration = candidate.get("estimated_duration_seconds")
	return float(duration) if duration != null else INF

func _selection_key(candidate: Dictionary) -> String:
	return "%s|%s" % [str(candidate.get("task_name", "")), str(candidate.get("target_id", ""))]
