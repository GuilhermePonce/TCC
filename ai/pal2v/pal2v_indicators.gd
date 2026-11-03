extends RefCounted
class_name PAL2vIndicators

static func normalize(value: float, lower_bound: float, upper_bound: float) -> Dictionary:
	if not is_finite(value) or not is_finite(lower_bound) or not is_finite(upper_bound):
		return _error("normalization_requires_finite_values")
	if upper_bound <= lower_bound:
		return _error("normalization_requires_upper_bound_greater_than_lower_bound")
	return {
		"ok": true,
		"value": clampf((value - lower_bound) / (upper_bound - lower_bound), 0.0, 1.0),
	}

static func missing_health(hp: float, max_hp: float) -> Dictionary:
	if not is_finite(hp) or not is_finite(max_hp):
		return _error("health_requires_finite_values")
	if max_hp <= 0.0:
		return _error("health_requires_positive_max_hp")
	return {
		"ok": true,
		"value": clampf(1.0 - hp / max_hp, 0.0, 1.0),
	}

static func validate(value: float, indicator_name: String = "indicator") -> Dictionary:
	if not is_finite(value):
		return _error("%s_is_not_finite" % indicator_name)
	if value < 0.0 or value > 1.0:
		return _error("%s_is_outside_unit_interval" % indicator_name)
	return {"ok": true, "value": value}

static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
