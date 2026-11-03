extends RefCounted
class_name FSMTransition

enum Condition { ACTOR_DEFEATED, TASK_AVAILABLE, NO_TASK, RECOVERY_NEEDED }

var from_state: String
var to_state: String
var priority: int
var condition: Condition

func _init(p_from: String, p_to: String, p_priority: int, p_condition: Condition) -> void:
	from_state = p_from
	to_state = p_to
	priority = p_priority
	condition = p_condition

func is_allowed(context: Dictionary) -> bool:
	if str(context.get("current_state", "")) != from_state:
		return false
	var actor_alive := bool(context.get("actor_alive", false))
	var task_active := str(context.get("task_status", "")) == "active"
	var candidates: Dictionary = context.get("candidates", {})
	match condition:
		Condition.ACTOR_DEFEATED:
			return not actor_alive
		Condition.RECOVERY_NEEDED:
			return actor_alive and from_state != to_state and bool(context.get("recover_needed", false))
		Condition.TASK_AVAILABLE:
			var deadline := float(context.get("deadlines", {}).get(to_state, INF))
			var current_deadline := float(context.get("current_deadline", INF))
			return actor_alive and candidates.has(to_state) and (not task_active or deadline < current_deadline \
				or (deadline <= current_deadline and priority > int(context.get("current_priority", 0))))
		Condition.NO_TASK:
			return actor_alive and not task_active and candidates.is_empty()
	return false

