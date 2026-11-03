extends RefCounted
class_name PerceptionComponent

func build_snapshot(world, observer_id: String = "") -> WorldSnapshot:
	var snapshot := WorldSnapshot.new()
	snapshot.setup_from_world(world, observer_id)
	return snapshot

# One copy of the world per cycle, viewed by every observer.
func build_snapshots(world, observer_ids: Array) -> Dictionary:
	var result := {}
	var shared := build_snapshot(world)
	for observer_id in observer_ids:
		result[observer_id] = shared.view_for(str(observer_id))
	return result
