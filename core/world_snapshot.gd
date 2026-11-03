extends RefCounted
class_name WorldSnapshot

var scenario_id: String = ""
var scenario_seed: int = 0
var elapsed_time: float = 0.0
var map_size: Vector2 = Vector2.ZERO
var observer_id: String = ""
var agents: Dictionary = {}
var enemies: Dictionary = {}
var villagers: Dictionary = {}
var obstacles: Dictionary = {}
var cages: Dictionary = {}
var chests: Dictionary = {}
var objectives: Array[String] = []
var events: Array = []
# Derived queries live only for this observation, never in the simulated world.
var task_query_cache: Dictionary = {}

# copy_records = false shares the world's records; use it only for read-only queries.
func setup_from_world(world, p_observer_id: String = "", copy_records: bool = true) -> void:
	task_query_cache.clear()
	scenario_id = world.scenario_id
	scenario_seed = world.scenario_seed
	elapsed_time = world.elapsed_time
	map_size = world.map_size
	observer_id = p_observer_id
	objectives = world.objectives.duplicate()
	events = world.events.duplicate(true) if copy_records else world.events

	agents = _copy_entities(world.agents, copy_records)
	enemies = _copy_entities(world.enemies, copy_records)
	villagers = _copy_entities(world.villagers, copy_records)
	obstacles = _copy_entities(world.obstacles, copy_records)
	cages = _copy_entities(world.cages, copy_records)
	chests = _copy_entities(world.chests, copy_records)

# Same observation seen by another observer; records are shared, the query cache is not.
func view_for(p_observer_id: String) -> WorldSnapshot:
	var view := WorldSnapshot.new()
	for field in ["scenario_id", "scenario_seed", "elapsed_time", "map_size", "agents", "enemies", "villagers", "obstacles", "cages", "chests", "objectives", "events"]:
		view.set(field, get(field))
	view.observer_id = p_observer_id
	return view

# Records sorted by id, so every query iterates them in a stable order.
func _copy_entities(source: Dictionary, copy_records: bool) -> Dictionary:
	var copied := {}
	var ids := source.keys()
	ids.sort()
	for id in ids:
		copied[id] = source[id].duplicate(true) if copy_records else source[id]
	return copied

func get_agent(id: String) -> Dictionary:
	return agents.get(id, {})

func get_entity(id: String) -> Dictionary:
	for collection in [agents, enemies, villagers, obstacles, cages, chests]:
		if collection.has(id):
			return collection[id]
	return {}

func get_entity_position(id: String) -> Vector2:
	return get_entity(id).get("position", Vector2.ZERO)

