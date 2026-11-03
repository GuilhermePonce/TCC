extends "res://ai/bt/bt_node.gd"
class_name BTActionNode

const TASK_QUERY := preload("res://ai/common/task_query.gd")

var branch_name: String = ""
var action_type: String = ""

func _init(p_branch_name: String = "", p_action_type: String = "") -> void:
	super._init("Do%s" % p_branch_name)
	branch_name = p_branch_name
	action_type = p_action_type

func tick(context) -> int:
	if action_type == AgentCapabilities.IDLE:
		context.select_task(branch_name, action_type)
	elif context.selected_branch != branch_name or context.selected_action != action_type:
		return Status.FAILURE
	var selected_action := TASK_QUERY.decision_action_type(
		context.snapshot, context.actor_id, context.selected_target_id, action_type
	)
	var feedback: Dictionary = context.execution_feedback
	if not feedback.is_empty() \
			and str(feedback.get("actor_id", "")) == context.actor_id \
			and str(feedback.get("target_id", "")) == context.selected_target_id \
			and str(feedback.get("action_type", "")) == selected_action:
		match str(feedback.get("phase", "")):
			"succeeded":
				return Status.SUCCESS
			"failed", "stale":
				return Status.FAILURE
	context.decision = TASK_QUERY.task_decision(
		context.snapshot, context.actor_id, branch_name, action_type, context.selected_target_id,
		{"bt_branch": branch_name}
	)
	return Status.RUNNING
