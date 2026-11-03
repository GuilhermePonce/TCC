extends RefCounted

# Task priorities come from the evaluation policy, so controllers and the reference evaluator share one source.
const POLICY_PATH := "res://config/evaluation_policy.json"

static var _policy: Dictionary = {}

static func policy() -> Dictionary:
	if _policy.is_empty():
		_policy = _load_policy()
	return _policy

static func get_specs(actor: Dictionary) -> Array[Dictionary]:
	var specs: Array[Dictionary] = []
	var roles: Dictionary = policy().get("roles", {})
	for raw_spec in roles.get(str(actor.get("role", "")), []):
		_append_if_capable(specs, actor, raw_spec)
	for raw_spec in policy().get("shared", []):
		_append_if_capable(specs, actor, raw_spec)
	specs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["priority"]) == int(b["priority"]):
			return str(a["rule"]) < str(b["rule"])
		return int(a["priority"]) > int(b["priority"])
	)
	return specs

static func priority_for(actor: Dictionary, rule_name: String) -> int:
	for spec in get_specs(actor):
		if str(spec["rule"]) == rule_name:
			return int(spec["priority"])
	return 0

static func _append_if_capable(specs: Array[Dictionary], actor: Dictionary, raw_spec) -> void:
	if not (raw_spec is Dictionary):
		return
	var capabilities: Array = actor.get("capabilities", [])
	if capabilities.has(str(raw_spec.get("action_type", ""))):
		specs.append({
			"rule": str(raw_spec.get("rule", "")),
			"action_type": str(raw_spec.get("action_type", "")),
			"priority": int(raw_spec.get("priority", 0)),
		})

static func _load_policy() -> Dictionary:
	var file := FileAccess.open(POLICY_PATH, FileAccess.READ)
	if file == null:
		push_error("Evaluation policy not found: %s" % POLICY_PATH)
		return {"version": "missing", "roles": {}, "shared": []}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		push_error("Evaluation policy must be a JSON object: %s" % POLICY_PATH)
		return {"version": "invalid", "roles": {}, "shared": []}
	return parsed
