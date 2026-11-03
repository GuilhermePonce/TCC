extends Node

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--check"]):
		var checks = load("res://tests/experiment_integration.gd").new()
		get_tree().quit(checks.run(get_tree()))
		return
	get_tree().quit(TextExperiment.new().run(args))
