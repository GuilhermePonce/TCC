extends "res://ai/bt/bt_node.gd"
class_name BTPrioritySelector

func tick(context) -> int:
	for child in children:
		var status: int = child.tick(context)
		if status != Status.FAILURE:
			return status
	return Status.FAILURE
