extends SceneTree
## Minimal headless test runner (no external framework).
##
## Copy to the project root as runner.gd, then run:
##   godot --headless --path <project> --script res://runner.gd
## Optional arguments:  --dir=res://tests  --timeout=60
## Write them after a quoted '--' in PowerShell (godot.ps1 ... --script res://runner.gd '--' --dir=res://tests/unit):
## an unquoted -- is eaten by PowerShell and never reaches Godot. The runner reads the
## options from OS.get_cmdline_user_args() and from the whole OS.get_cmdline_args(), so
## they also work when the -- is lost.
##
## Tests live in <dir>/**/test_*.gd. Each file `extends RefCounted`; every method
## named test_* is run in name order and may take one Callable argument:
##   func test_add(check: Callable) -> void:   # exactly one argument is required
##       check.call(add(2, 3) == 5, "add(2, 3) is 5")
## A test may `await` (timers, signals); the runner waits for it to finish.
##
## Exit code: 0 = all passed, 1 = a failure, zero tests, an unloadable test
## file, a test that made no check, or the time limit was hit.

const DEFAULT_DIR := "res://tests"
const DEFAULT_TIMEOUT_SEC := 60.0

var executed := 0
var failures := 0
var checks_in_test := 0
var finished := false


func check(condition: bool, message: String = "") -> void:
	checks_in_test += 1
	if not condition:
		failures += 1
		printerr("FAIL: " + message)


func _initialize() -> void:
	# Wait one frame so the SceneTree is fully running and timers work in tests.
	run_tests.call_deferred()


func _arg(prefix: String, fallback: String) -> String:
	var all: Array = []
	all.append_array(OS.get_cmdline_user_args())
	all.append_array(OS.get_cmdline_args())
	for arg in all:
		if String(arg).begins_with(prefix):
			return String(arg).substr(prefix.length())
	return fallback


func collect(path: String) -> Array[String]:
	var files: Array[String] = []
	var dir := DirAccess.open(path)
	if dir == null:
		return files
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if dir.current_is_dir():
			if not entry.begins_with("."):
				files.append_array(collect(path.path_join(entry)))
		elif entry.begins_with("test_") and entry.ends_with(".gd"):
			files.append(path.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()
	files.sort()
	return files


func _on_timeout() -> void:
	if finished:
		return
	failures += 1
	printerr("FAIL: time limit reached; a test is probably awaiting a signal that never comes")
	_finish()


func _finish() -> void:
	finished = true
	if executed == 0:
		failures += 1
		printerr("FAIL: no tests executed")
	print("Tests: %d, failures: %d" % [executed, failures])
	quit(1 if failures > 0 else 0)


func run_tests() -> void:
	var timeout := float(_arg("--timeout=", str(DEFAULT_TIMEOUT_SEC)))
	create_timer(timeout).timeout.connect(_on_timeout)
	for path in collect(_arg("--dir=", DEFAULT_DIR)):
		var script = load(path)
		if script == null or not script.can_instantiate():
			failures += 1
			printerr("FAIL: cannot load " + path)
			continue
		var instance = script.new()
		var names: Array[String] = []
		var arg_counts := {}
		for method in instance.get_method_list():
			if String(method.name).begins_with("test_"):
				names.append(method.name)
				arg_counts[method.name] = method.args.size()
		names.sort()
		for method_name in names:
			if finished:
				return
			executed += 1
			checks_in_test = 0
			print("RUN: ", path, "::", method_name)
			if arg_counts[method_name] != 1:
				failures += 1
				printerr("FAIL: %s::%s must take one argument: (check: Callable)" % [path, method_name])
				continue
			await instance.call(method_name, check)
			if checks_in_test == 0:
				# A runtime error ends a GDScript function early and looks like a pass.
				failures += 1
				printerr("FAIL: %s::%s made no checks (aborted by an error, or nothing asserted)" % [path, method_name])
	if not finished:
		_finish()
