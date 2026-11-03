extends RefCounted
class_name FSMState

const TASK_QUERY := preload("res://ai/common/task_query.gd")

const IDLE := TASK_QUERY.IDLE
const DEFEATED := TASK_QUERY.DEFEATED
const RECOVER_RESOURCES := TASK_QUERY.RECOVER_RESOURCES

var state_name: String
var action_type: String
var priority: int
var target_id: String = ""

func _init(p_name: String, p_action: String, p_priority: int) -> void:
	state_name = p_name
	action_type = p_action
	priority = p_priority

func enter(p_target_id: String) -> void:
	target_id = p_target_id

func exit() -> void:
	target_id = ""

func decide(snapshot: WorldSnapshot, actor_id: String) -> Decision:
	return TASK_QUERY.task_decision(snapshot, actor_id, state_name, action_type, target_id)

func find_target(snapshot: WorldSnapshot, actor_id: String) -> String:
	return TASK_QUERY.find_target(snapshot, actor_id, state_name, action_type)

func get_task_status(snapshot: WorldSnapshot, actor_id: String) -> String:
	return TASK_QUERY.get_task_status(snapshot, actor_id, state_name, action_type, target_id)
