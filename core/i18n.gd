extends RefCounted
## Chinese source strings are the built-in fallback. Register additional
## packs here so exported builds include them even with resource filtering.
const PACKS := {"zh":{}, "en":preload("res://core/lang/en.gd").TEXT}
const PATH := "user://language.cfg"
static var code: String = "zh"
static var preference: String = "auto"


static func init() -> void:
	var settings := ConfigFile.new()
	var requested := "auto"
	if settings.load(PATH) == OK:
		requested = str(settings.get_value("ui", "language", "auto"))
	_select(requested)


static func set_language(requested: String) -> void:
	_select(requested)
	var settings := ConfigFile.new()
	settings.set_value("ui", "language", preference)
	var err := settings.save(PATH)
	if err != OK:
		push_warning("Could not save language preference: " + error_string(err))


static func _select(requested: String) -> void:
	preference = requested if PACKS.has(requested) else "auto"
	var local := OS.get_locale_language().to_lower()
	code = (local if PACKS.has(local) else "en") if preference == "auto" else preference
	TranslationServer.set_locale(code)


static func tr_text(s: String, fallback: String = "") -> String:
	if code == "zh":
		return s
	return PACKS.get(code, {}).get(s, s if fallback.is_empty() else fallback)
