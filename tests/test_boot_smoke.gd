extends RefCounted


func test_main_scene_loads(check: Callable) -> void:
	var packed := ResourceLoader.load("res://scenes/Main.tscn") as PackedScene
	check.call(packed != null, "Main.tscn loads as PackedScene")
	if packed == null:
		return
	var instance := packed.instantiate()
	check.call(instance != null, "Main.tscn instantiates")
	check.call(instance.get_script() != null, "Main.tscn root has script attached")
	check.call(instance.has_node("Camera3D"), "Main.tscn has Camera3D")
	check.call(instance.has_node("HUD/StatusLabel"), "Main.tscn has HUD/StatusLabel")
	instance.free()
