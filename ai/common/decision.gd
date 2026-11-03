extends RefCounted
class_name Decision

var actor_id: String = ""
var action_type: String = "idle"
var target_id: String = ""
var target_position: Vector2 = Vector2.ZERO
var metadata: Dictionary = {}

func _init(
	p_action_type: String = "idle",
	p_actor_id: String = "",
	p_target_id: String = "",
	p_target_position: Vector2 = Vector2.ZERO,
	p_metadata: Dictionary = {}
) -> void:
	action_type = p_action_type
	actor_id = p_actor_id
	target_id = p_target_id
	target_position = p_target_position
	metadata = p_metadata.duplicate(true)
