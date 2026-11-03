extends Resource
class_name PAL2vSettings

const AGGREGATIONS := ["maximum", "mean_favorable"]
const COST_BASES := ["available", "capacity"]

@export_range(0.001, 1000.0, 0.001) var reference_enemy_damage: float = 18.0
@export_range(0.0, 10.0, 0.01) var movement_margin: float = 0.5
@export_range(0.001, 10.0, 0.001) var movement_prediction_seconds: float = 0.2
@export_range(0.000001, 0.1, 0.000001) var tie_epsilon: float = 0.000001
# maximum: mu and lambda are the strongest source (legacy).
# mean_favorable: mu is the mean of favorable sources; lambda keeps the strongest contrary source.
@export_enum("maximum", "mean_favorable") var evidence_aggregation: String = "mean_favorable"
# available: cost is the fraction of the resource currently held (legacy; saturates near depletion).
# capacity: cost is the fraction of the resource capacity consumed by one use.
@export_enum("available", "capacity") var cost_basis: String = "capacity"

func validation_error() -> String:
	for field in ["reference_enemy_damage", "movement_prediction_seconds", "tie_epsilon"]:
		var value := float(get(field))
		if not is_finite(value) or value <= 0.0:
			return "pal2v_setting_must_be_finite_and_positive:%s" % field
	if not is_finite(movement_margin) or movement_margin < 0.0:
		return "pal2v_setting_must_be_finite_and_nonnegative:movement_margin"
	if not AGGREGATIONS.has(evidence_aggregation):
		return "pal2v_setting_unknown_value:evidence_aggregation"
	if not COST_BASES.has(cost_basis):
		return "pal2v_setting_unknown_value:cost_basis"
	return ""
