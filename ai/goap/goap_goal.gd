extends RefCounted

var goal_name: String = ""
var target_id: String = ""
var priority: int = 0
var desired_state: Dictionary = {}
var task_name: String = ""
var deadline: float = INF

func _init(p_name: String, p_target_id: String, p_priority: int, p_desired_state: Dictionary) -> void:
	goal_name = p_name
	target_id = p_target_id
	priority = p_priority
	desired_state = p_desired_state.duplicate(true)

func is_satisfied(world_state: Dictionary) -> bool:
	for fact in desired_state:
		if not world_state.has(fact) or world_state[fact] != desired_state[fact]:
			return false
	return true

func goal_id() -> String:
	return "%s|%s" % [goal_name, target_id]
