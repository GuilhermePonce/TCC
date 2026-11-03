extends AIController
class_name BTController

const TASK_QUERY := preload("res://ai/common/task_query.gd")
const TASK_CATALOG := preload("res://ai/common/task_catalog.gd")
const BT_CONTEXT_SCRIPT := preload("res://ai/bt/bt_context.gd")
const BT_NODE_SCRIPT := preload("res://ai/bt/bt_node.gd")
const BT_SELECTOR_SCRIPT := preload("res://ai/bt/bt_selector.gd")
const BT_SEQUENCE_SCRIPT := preload("res://ai/bt/bt_sequence.gd")
const BT_TASK_CONDITION_SCRIPT := preload("res://ai/bt/bt_task_condition.gd")
const BT_ACTION_SCRIPT := preload("res://ai/bt/bt_action_node.gd")

var root: BTPrioritySelector
var context: BTContext = BT_CONTEXT_SCRIPT.new()
var _branch_priorities: Dictionary = {}
var _active_branch: String = TASK_QUERY.IDLE
var _pending_feedback: Dictionary = {}

func _init() -> void:
	architecture_name = "BEHAVIOR_TREE"

func initialize(p_agent_id: String, world) -> void:
	super.initialize(p_agent_id, world)
	_configure_tree(world.agents.get(agent_id, {}))
	_active_branch = TASK_QUERY.IDLE
	_pending_feedback.clear()

func decide(snapshot: WorldSnapshot) -> Decision:
	var actor := snapshot.get_agent(agent_id)
	if not bool(actor.get("alive", false)):
		_active_branch = TASK_QUERY.DEFEATED
		return Decision.new(AgentCapabilities.IDLE, agent_id)

	context.begin(snapshot, agent_id, _pending_feedback)
	context.recovering = _active_branch == TASK_QUERY.RECOVER_RESOURCES
	_order_branches(snapshot)
	var status: int = root.tick(context) if root != null else BT_NODE_SCRIPT.Status.FAILURE
	if not _pending_feedback.is_empty():
		_pending_feedback.clear()
		if status != BT_NODE_SCRIPT.Status.RUNNING:
			context.begin(snapshot, agent_id)
			_order_branches(snapshot)
			status = root.tick(context) if root != null else BT_NODE_SCRIPT.Status.FAILURE
	if status == BT_NODE_SCRIPT.Status.FAILURE or context.decision == null:
		context.select_task(TASK_QUERY.IDLE, AgentCapabilities.IDLE)
		context.decision = Decision.new(AgentCapabilities.IDLE, agent_id, "", Vector2.ZERO, {"bt_branch": TASK_QUERY.IDLE})
	_active_branch = str(context.decision.metadata.get("bt_branch", TASK_QUERY.IDLE))
	return context.decision

func on_action_result(_decision: Decision, result: Dictionary) -> void:
	if str(result.get("phase", "")) in ["succeeded", "failed", "stale"]:
		_pending_feedback = result.duplicate(true)

func on_agent_defeated(_timestamp: float) -> void:
	_active_branch = TASK_QUERY.DEFEATED

func get_policy_graph(_snapshot: WorldSnapshot) -> Dictionary:
	var graph := {"nodes": {}, "edges": {}}
	_add_graph_node(graph, root, "")
	return graph

func _add_graph_node(graph: Dictionary, node, parent_id: String) -> void:
	var kind := "selector" if node is BT_SELECTOR_SCRIPT else "sequence" if node is BT_SEQUENCE_SCRIPT else "condition" if node is BT_TASK_CONDITION_SCRIPT else "action"
	var node_id: String = "%s/%s?%s" % [parent_id, node.node_name, kind] if not parent_id.is_empty() else node.node_name
	graph["nodes"][node_id] = kind
	if not parent_id.is_empty():
		graph["edges"]["%s>%s" % [parent_id, node_id]] = "child"
	for child in node.children:
		_add_graph_node(graph, child, node_id)

func _configure_tree(actor: Dictionary) -> void:
	root = BT_SELECTOR_SCRIPT.new("RootPrioritySelector")
	_branch_priorities.clear()
	_add_task(actor, TASK_QUERY.RECOVER_RESOURCES, AgentCapabilities.RECOVER_RESOURCES, 500)
	for spec in TASK_CATALOG.get_specs(actor):
		_add_task(actor, str(spec["rule"]), str(spec["action_type"]), int(spec["priority"]))
	_branch_priorities[TASK_QUERY.IDLE] = 0
	_branch_priorities[TASK_QUERY.DEFEATED] = 1000
	root.add_child_node(BT_ACTION_SCRIPT.new(TASK_QUERY.IDLE, AgentCapabilities.IDLE))

func _order_branches(snapshot: WorldSnapshot) -> void:
	if not TASK_QUERY.has_pending_deadlines(snapshot):
		# Restore ordinary priority after a deadline ends, preserving lazy conditions.
		root.children.sort_custom(func(a, b) -> bool: return int(_branch_priorities.get(a.node_name, 0)) > int(_branch_priorities.get(b.node_name, 0)))
		return
	var deadlines := {}
	for branch in root.children:
		if branch.children.is_empty():
			continue
		var condition = branch.children[0]
		var target_id := TASK_QUERY.find_target(snapshot, agent_id, condition.branch_name, condition.action_type)
		context.task_targets[condition.branch_name] = target_id
		deadlines[branch.node_name] = TASK_QUERY.task_deadline(snapshot, condition.branch_name, target_id) if not target_id.is_empty() else INF
	root.children.sort_custom(func(a, b) -> bool:
		var left := float(deadlines.get(a.node_name, INF))
		var right := float(deadlines.get(b.node_name, INF))
		return left < right if left != right else int(_branch_priorities.get(a.node_name, 0)) > int(_branch_priorities.get(b.node_name, 0))
	)

func _add_task(actor: Dictionary, branch_name: String, action_type: String, priority: int) -> void:
	var capabilities: Array = actor.get("capabilities", [])
	if not capabilities.has(action_type):
		return
	var branch = BT_SEQUENCE_SCRIPT.new(branch_name)
	branch.add_child_node(BT_TASK_CONDITION_SCRIPT.new(branch_name, action_type))
	branch.add_child_node(BT_ACTION_SCRIPT.new(branch_name, action_type))
	root.add_child_node(branch)
	_branch_priorities[branch_name] = priority
