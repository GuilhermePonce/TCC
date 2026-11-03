extends RefCounted
class_name BTContext

var snapshot: WorldSnapshot
var actor_id: String = ""
var selected_branch: String = ""
var selected_action: String = ""
var selected_target_id: String = ""
var decision: Decision
var execution_feedback: Dictionary = {}
var recovering: bool = false
var task_targets: Dictionary = {}

func begin(p_snapshot: WorldSnapshot, p_actor_id: String, p_execution_feedback: Dictionary = {}) -> void:
	snapshot = p_snapshot
	actor_id = p_actor_id
	selected_branch = ""
	selected_action = ""
	selected_target_id = ""
	decision = null
	task_targets.clear()
	execution_feedback = p_execution_feedback.duplicate(true)

func select_task(branch_name: String, action_type: String, target_id: String = "") -> void:
	selected_branch = branch_name
	selected_action = action_type
	selected_target_id = target_id
