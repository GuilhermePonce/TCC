extends RefCounted
class_name AIControllerFactory

const BT_CONTROLLER_SCRIPT := preload("res://ai/bt/bt_controller.gd")
const GOAP_CONTROLLER_SCRIPT := preload("res://ai/goap/goap_controller.gd")
const PAL2V_CONTROLLER_SCRIPT := preload("res://ai/pal2v/pal2v_controller.gd")

const FSM := "FSM"
const BT := "BEHAVIOR_TREE"
const GOAP := "GOAP"
const PAL2V := "PAL2V"
# Ablation: same PAL2v evidence, but selection by the linear degree (mu - lambda + 1) / 2,
# without the Para-Analyzer contradiction correction. Measures what the correction adds.
const PAL2V_NO_PAN := "PAL2V_NO_PAN"

static func normalize_architecture(value: String) -> String:
	match value.strip_edges().to_upper():
		"FSM":
			return FSM
		"BT", "BEHAVIOR_TREE", "BEHAVIORTREE":
			return BT
		"GOAP":
			return GOAP
		"PAL2V", "PAL2", "LPA2V":
			return PAL2V
		"PAL2V_NO_PAN", "PAL2V-NO-PAN", "PAL2VNOPAN", "NOPAN":
			return PAL2V_NO_PAN
	return ""

static func create(architecture: String) -> AIController:
	match normalize_architecture(architecture):
		FSM:
			return FSMController.new()
		BT:
			return BT_CONTROLLER_SCRIPT.new()
		GOAP:
			return GOAP_CONTROLLER_SCRIPT.new()
		PAL2V:
			return PAL2V_CONTROLLER_SCRIPT.new()
		PAL2V_NO_PAN:
			var ablation = PAL2V_CONTROLLER_SCRIPT.new()
			ablation.architecture_name = PAL2V_NO_PAN
			ablation.score_key = "uncorrected_mu_er"
			return ablation
	return null
