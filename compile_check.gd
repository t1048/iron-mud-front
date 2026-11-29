extends SceneTree
## Loads every .gd file under a folder and fails if any of them does not compile.
##
## A startup check (--quit-after) only compiles the scripts the main scene reaches.
## This one also catches a script nothing references yet, for example after a file
## was moved or a function was renamed.
##
## Copy to the project root as compile_check.gd, then run:
##   godot.ps1 --path <project> --script res://compile_check.gd *> compile.log
## Options: --dir=res://  --timeout=120  (write them after a quoted '--' in PowerShell;
## they are also read from OS.get_cmdline_args(), so they work when the -- is lost).
## Folders named addons and folders starting with "." (such as .godot) are skipped,
## and so are folders that contain a .gdignore file.
##
## How a failure shows: load() on a script with a parse or compile error still returns
## a GDScript object (not null), but can_instantiate() is false and the engine logs
## "Parse Error". A missing file returns null.
##
## Output: the last line is "Scripts: N, failures: M". Exit code: 0 = every script
## compiled, 1 = a failure, zero scripts found, or the time limit was hit.

const DEFAULT_DIR := "res://"
const DEFAULT_TIMEOUT_SEC := 120.0
const SKIP_DIRS := ["addons"]

var finished := false
var scanned := 0


func _initialize() -> void:
	# The timer is created first so that an error later in this script cannot leave
	# Godot running forever while it holds the lock.
	var timeout := float(_arg("--timeout=", str(DEFAULT_TIMEOUT_SEC)))
	create_timer(timeout).timeout.connect(_on_timeout)
	run.call_deferred()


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
			var sub := path.path_join(entry)
			if not entry.begins_with(".") and not SKIP_DIRS.has(entry) \
					and not FileAccess.file_exists(sub.path_join(".gdignore")):
				files.append_array(collect(sub))
		elif entry.ends_with(".gd"):
			files.append(path.path_join(entry))
		entry = dir.get_next()
	dir.list_dir_end()
	files.sort()
	return files


func _on_timeout() -> void:
	if finished:
		return
	printerr("FAIL: time limit reached")
	finished = true
	print("Scripts: %d, failures: 1" % scanned)
	quit(1)


func run() -> void:
	var scripts := collect(_arg("--dir=", DEFAULT_DIR))
	var failures := 0
	scanned = scripts.size()
	if scripts.is_empty():
		failures += 1
		printerr("FAIL: no scripts found")
	for path in scripts:
		var script = load(path)
		if script == null or not script.can_instantiate():
			failures += 1
			printerr("FAIL: cannot compile " + path)
	finished = true
	print("Scripts: %d, failures: %d" % [scripts.size(), failures])
	quit(1 if failures > 0 else 0)
