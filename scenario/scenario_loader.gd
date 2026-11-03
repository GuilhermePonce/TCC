extends RefCounted
class_name ScenarioLoader

var validator := ScenarioValidator.new()

func load_definition(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"definition": {},
			"validation": {"valid": false, "errors": ["Error in file: %s" % path], "warnings": []},
		}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return {
			"ok": false,
			"definition": {},
			"validation": {"valid": false, "errors": ["JSON root must be object"], "warnings": []},
		}
	var validation := validator.validate(parsed)
	return {
		"ok": bool(validation.get("valid", false)),
		"definition": parsed,
		"validation": validation,
	}
