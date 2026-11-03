extends RefCounted
class_name ExperimentSeeds

const MAX_SAFE_SEED := 9007199254740991

static func derive(parts: Array) -> int:
	# 52 bits remain exact after a JSON round trip through floating-point numbers.
	return JSON.stringify(parts).sha256_text().substr(0, 13).hex_to_int()
