extends "res://ai/bt/bt_node.gd"
class_name BTReactiveSequence

func tick(context) -> int:
	for child in children:
		var status: int = child.tick(context)
		if status != Status.SUCCESS:
			return status
	return Status.SUCCESS
