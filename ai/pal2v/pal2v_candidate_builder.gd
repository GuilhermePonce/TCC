extends RefCounted
class_name PAL2vCandidateBuilder

const TASK_CATALOG := preload("res://ai/common/task_catalog.gd")

static func build(snapshot: WorldSnapshot, actor_id: String, settings: PAL2vSettings = PAL2vIndicatorAdapter.DEFAULT_SETTINGS) -> Dictionary:
	var actor := snapshot.get_agent(actor_id)
	if actor.is_empty():
		return _error("actor_not_found:%s" % actor_id)
	if not bool(actor.get("alive", false)):
		return _error("actor_not_alive:%s" % actor_id)
	var configuration_error := settings.validation_error()
	if not configuration_error.is_empty():
		return _error(configuration_error)

	var candidates: Array[Dictionary] = []
	var errors: Array[Dictionary] = []
	var specs := TASK_CATALOG.get_specs(actor)
	var earliest_deadline := AITaskQuery.earliest_deadline(snapshot, actor_id)
	specs.append({"rule": AITaskQuery.RECOVER_RESOURCES, "action_type": AgentCapabilities.RECOVER_RESOURCES})
	for spec in specs:
		var task_name := str(spec.get("rule", ""))
		var semantic_action_type := str(spec.get("action_type", ""))
		if task_name == AITaskQuery.RECOVER_RESOURCES and not AITaskQuery.should_recover(snapshot, actor_id, str(actor.get("current_action", "")) == AgentCapabilities.RECOVER_RESOURCES):
			continue
		var target_ids := AITaskQuery.find_targets(snapshot, actor_id, task_name, semantic_action_type)
		for target_id in target_ids:
			var selected_action_type := AITaskQuery.decision_action_type(
				snapshot,
				actor_id,
				target_id,
				semantic_action_type
			)
			var capabilities: Array = actor.get("capabilities", [])
			if not capabilities.has(selected_action_type):
				continue
			if selected_action_type == AgentCapabilities.MOVE and float(actor.get("move_speed", 0.0)) <= 0.0:
				continue

			var adapted := PAL2vIndicatorAdapter.build(
				snapshot,
				actor_id,
				task_name,
				semantic_action_type,
				selected_action_type,
				target_id,
				settings,
				earliest_deadline
			)
			if not bool(adapted.get("ok", false)):
				errors.append(_candidate_error(task_name, target_id, str(adapted.get("error", "adapter_failed"))))
				continue

			var evidence := PAL2vEvidence.build(selected_action_type, adapted["indicators"], settings.evidence_aggregation)
			if not bool(evidence.get("ok", false)):
				errors.append(_candidate_error(task_name, target_id, str(evidence.get("error", "evidence_failed"))))
				continue
			var pan := PAL2vPAN.analyze(float(evidence["mu"]), float(evidence["lambda"]))
			if not bool(pan.get("ok", false)):
				errors.append(_candidate_error(task_name, target_id, str(pan.get("error", "pan_failed"))))
				continue

			var candidate_id := "%s|%s|%s" % [task_name, selected_action_type, target_id]
			candidates.append({
				"candidate_id": candidate_id,
				"actor_id": actor_id,
				"task_name": task_name,
				"action_type": selected_action_type,
				"semantic_action_type": semantic_action_type,
				"target_id": target_id,
				"indicators": adapted["indicators"],
				"action_context": adapted["action_context"],
				"deadline": adapted["action_context"]["deadline"],
				"estimated_duration_seconds": adapted["action_context"]["estimated_duration_seconds"],
				"evidence": evidence,
				"pan": pan,
			})

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["candidate_id"]) < str(b["candidate_id"])
	)
	# A failed candidate is reported but does not suppress the candidates that were evaluated.
	return {
		"ok": errors.is_empty() or not candidates.is_empty(),
		"actor_id": actor_id,
		"candidates": candidates,
		"errors": errors,
	}

static func _candidate_error(task_name: String, target_id: String, message: String) -> Dictionary:
	return {
		"task_name": task_name,
		"target_id": target_id,
		"error": message,
	}

static func _error(message: String) -> Dictionary:
	return {
		"ok": false,
		"error": message,
		"candidates": [],
		"errors": [],
	}
