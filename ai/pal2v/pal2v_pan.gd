extends RefCounted
class_name PAL2vPAN

static func analyze(mu: float, contrary_evidence: float) -> Dictionary:
	var mu_validation := PAL2vIndicators.validate(mu, "mu")
	if not bool(mu_validation.get("ok", false)):
		return mu_validation
	var lambda_validation := PAL2vIndicators.validate(contrary_evidence, "lambda")
	if not bool(lambda_validation.get("ok", false)):
		return lambda_validation

	var certainty_degree := mu - contrary_evidence
	var contradiction_degree := mu + contrary_evidence - 1.0
	var distance := sqrt(
		pow(1.0 - absf(certainty_degree), 2.0)
		+ pow(contradiction_degree, 2.0)
	)
	var resulting_certainty_degree := 0.0
	if distance <= 1.0:
		if certainty_degree > 0.0:
			resulting_certainty_degree = 1.0 - distance
		elif certainty_degree < 0.0:
			resulting_certainty_degree = distance - 1.0

	var resulting_evidence := clampf((resulting_certainty_degree + 1.0) / 2.0, 0.0, 1.0)
	var uncorrected_evidence := clampf((certainty_degree + 1.0) / 2.0, 0.0, 1.0)
	return {
		"ok": true,
		"mu": mu,
		"lambda": contrary_evidence,
		"dc": certainty_degree,
		"dct": contradiction_degree,
		"distance": distance,
		"dcr": resulting_certainty_degree,
		"mu_er": resulting_evidence,
		"uncorrected_mu_er": uncorrected_evidence,
		"pan_correction": resulting_evidence - uncorrected_evidence,
	}

