extends RefCounted
class_name AgentCapabilities

const MOVE := "move"
const ATTACK_MELEE := "attack_melee"
const ATTACK_RANGED := "attack_ranged"
const ATTACK_OBSTACLE := "attack_obstacle"
const HEAL_ALLY := "heal_ally"
const HEAL_VILLAGER := "heal_villager"
const INTERACT := "interact"
const RESCUE := "rescue"
const REPOSITION := "reposition"
const IDLE := "idle"
const RECOVER_RESOURCES := "recover_resources"
# Key or break: a locked cage opens with the key from its chest, or the warrior breaks it.
const OPEN_CHEST := "open_chest"
const BREAK_CAGE := "break_cage"

# Actions available to each role; every agent can also idle and recover resources.
static func for_role(role: String) -> Array[String]:
	var actions: Array[String] = []
	match role:
		"warrior":
			actions.assign([MOVE, ATTACK_MELEE, ATTACK_OBSTACLE, INTERACT, RESCUE])
		"archer":
			actions.assign([MOVE, ATTACK_RANGED, REPOSITION, INTERACT, RESCUE])
		"cleric":
			actions.assign([MOVE, HEAL_ALLY, HEAL_VILLAGER, INTERACT, RESCUE])
		_:
			actions.assign([MOVE, IDLE, RECOVER_RESOURCES])
			return actions
	actions.append_array([IDLE, RECOVER_RESOURCES, OPEN_CHEST])
	if role == "warrior":
		actions.append(BREAK_CAGE)
	return actions
