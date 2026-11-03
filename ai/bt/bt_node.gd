extends RefCounted
class_name BTNode

enum Status { SUCCESS, FAILURE, RUNNING }

var node_name: String = "BTNode"
var children: Array = []

func _init(p_node_name: String = "BTNode") -> void:
	node_name = p_node_name

func add_child_node(child) -> void:
	children.append(child)

func tick(_context) -> int:
	return Status.FAILURE
