extends RefCounted

# Checks for the key-or-break mechanic (benchmark scenarios T2 and T3).

func run(check: Callable) -> void:
	_test_key_or_break(check)
	_test_architectures(check)

func _definition(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("%s/%s.json" % [BenchmarkSuite.SCENARIO_DIR, name]))

func _snapshot(world: WorldState, actor_id: String) -> WorldSnapshot:
	var snapshot := WorldSnapshot.new()
	snapshot.setup_from_world(world, actor_id)
	return snapshot

func _world(definition: Dictionary) -> WorldState:
	var world := WorldState.new()
	world.configure_from_scenario(definition)
	return world

func _test_key_or_break(check: Callable) -> void:
	var definition := _definition("T2-A")
	var world := _world(definition)
	check.call(world.agents["warrior"]["capabilities"].has("break_cage") and world.agents["archer"]["capabilities"].has("open_chest") and not world.agents["archer"]["capabilities"].has("break_cage"), "only the warrior breaks cages; every role opens chests")
	var executor := ActionExecutor.new()
	var cage_id := str(definition["cages"][0]["id"])
	var chest_id := str(definition["chests"][0]["id"])
	var archer: Dictionary = world.agents["archer"]
	archer["position"] = world.cages[cage_id]["position"]
	var denied := executor.execute(world, Decision.new("interact", "archer", cage_id), 0.1)
	check.call(not denied["valid"] and denied["reason"] == "missing_key" and bool(world.cages[cage_id]["locked"]), "locked cage needs its key")
	var snapshot := _snapshot(world, "archer")
	check.call(not AITaskQuery.is_eligible(snapshot, "archer", AITaskQuery.OPEN_CAGE, snapshot.cages[cage_id]) and AITaskQuery.is_eligible(snapshot, "archer", AITaskQuery.OPEN_CHEST, snapshot.chests[chest_id]), "without the key only the chest is a task")
	archer["position"] = world.chests[chest_id]["position"]
	var taken := executor.execute(world, Decision.new("open_chest", "archer", chest_id), 0.1)
	check.call(taken["completed"] and archer["items"].has(cage_id), "opening the chest gives the key")
	snapshot = _snapshot(world, "archer")
	check.call(not AITaskQuery.is_eligible(snapshot, "cleric", AITaskQuery.OPEN_CHEST, snapshot.chests[chest_id]), "an opened chest is no longer a task")
	archer["position"] = world.cages[cage_id]["position"]
	var opened := executor.execute(world, Decision.new("interact", "archer", cage_id), 0.1)
	check.call(opened["completed"] and not bool(world.cages[cage_id]["locked"]) and not archer["items"].has(cage_id), "the key opens the cage and is used up")
	var breaking := _world(definition)
	var warrior: Dictionary = breaking.agents["warrior"]
	warrior["position"] = breaking.cages[cage_id]["position"]
	warrior["energy"] = 1000.0
	warrior["max_energy"] = 1000.0
	var strikes := 0
	while bool(breaking.cages[cage_id]["locked"]) and strikes < 40:
		executor.execute(breaking, Decision.new("break_cage", "warrior", cage_id), 1.0)
		breaking.advance_time(1.0)
		strikes += 1
	check.call(not bool(breaking.cages[cage_id]["locked"]) and strikes == ceili(float(definition["cages"][0]["break_hp"]) / float(warrior["melee_damage"])), "breaking the cage takes break_hp / melee damage strikes")

func _test_architectures(check: Callable) -> void:
	var definition := _definition("T3-A")
	for architecture in BenchmarkSuite.ARCHITECTURES:
		var runner := ExperimentRunner.new()
		check.call(bool(runner.load_definition(definition, architecture)["ok"]), "keyed scenario loads: %s" % architecture)
		check.call(bool(runner.run_to_completion()["success"]), "keyed scenario is completed: %s" % architecture)
		var cage: Dictionary = runner.world.cages["cage_01"]
		check.call(bool(runner.world.chests["chest_cage_01"]["opened"]) or int(cage["hp"]) < int(cage["break_hp"]), "key or break is used: %s" % architecture)
