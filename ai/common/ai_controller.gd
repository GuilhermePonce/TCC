extends RefCounted
class_name AIController

var agent_id: String = ""
var architecture_name: String = "BASE"

func initialize(p_agent_id: String, _world) -> void:
	agent_id = p_agent_id

func decide(_snapshot) -> Decision:
	return Decision.new(AgentCapabilities.IDLE, agent_id)

func on_agent_defeated(_timestamp: float) -> void:
	pass

func on_action_result(_decision: Decision, _result: Dictionary) -> void:
	pass

# Policy as a labeled graph for structural comparison: {"nodes": {id: kind}, "edges": {"from>to": label}}.
func get_policy_graph(_snapshot: WorldSnapshot) -> Dictionary:
	return {"nodes": {}, "edges": {}}
