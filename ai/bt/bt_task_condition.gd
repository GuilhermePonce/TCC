extends "res://ai/bt/bt_node.gd"
class_name BTTaskCondition

const TASK_QUERY := preload("res://ai/common/task_query.gd")

var branch_name: String = ""
var action_type: String = ""

func _init(p_branch_name: String = "", p_action_type: String = "") -> void:
	super._init("Can%s" % p_branch_name)
	branch_name = p_branch_name
	action_type = p_action_type

func tick(context) -> int:
	if branch_name == TASK_QUERY.RECOVER_RESOURCES and not TASK_QUERY.should_recover(context.snapshot, context.actor_id, context.recovering):
		return Status.FAILURE
	var target_id: String = context.task_targets[branch_name] if context.task_targets.has(branch_name) else TASK_QUERY.find_target(context.snapshot, context.actor_id, branch_name, action_type)
	if target_id.is_empty():
		return Status.FAILURE
	context.select_task(branch_name, action_type, target_id)
	return Status.SUCCESS
