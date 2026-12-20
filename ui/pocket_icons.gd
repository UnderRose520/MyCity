extends RefCounted
## Pocket toolbar artwork. Every path is on the same 24-unit optical grid.
## The raster keeps 4x device detail, but lays out at its requested UI size.

const PATHS := {
	"done":"M4 12L10 18L21 5",
	"extend":"M3 19Q3 11 10 11H21 M16 6L21 11L16 16",
	"new_start":"M4 18L10 12M14 7H22M18 3V11",
	"mainlines": "M6 20V4 M2 8L6 4L10 8 M18 4V20 M14 16L18 20L22 16",
	"ml_level": "M2 14L12 19L22 14 M2 9L12 4L22 9L12 14Z",
	"port_auto": "M4 10A8 8 0 1 1 5 17 M4 4V10H10",
	"arc": "M5 19A9 9 0 1 1 20 8 M16 7L20 9L21 4",
	"extend_run": "M3 19Q3 11 10 11H21 M16 6L21 11L16 16",
	"curve": "M3 18C12 18 10 6 21 6 M3 16V20 M21 4V8 M4 6H7 M17 18H20",
	"curve_edit": "M3 19C11 19 12 5 21 5 M3 16V22 M21 2V8 M9 6L16 18 M7 6H11 M14 18H18",
	"curve_detail": "M3 7H7 M11 7H21 M3 17H13 M17 17H21 M9 5A2 2 0 1 0 9 9A2 2 0 1 0 9 5 M15 15A2 2 0 1 0 15 19A2 2 0 1 0 15 15",
	"help": "M12 2.5A9.5 9.5 0 1 0 12 21.5A9.5 9.5 0 1 0 12 2.5 M9 9C9 5.3 15.5 5 15.5 9C15.5 11.6 12 11.5 12 13.5 M12 17V17.1",
	"cars": "M3 11L6 5H18L21 11V18H3Z M3 11H21 M7 14.5H8 M16 14.5H17 M6 18V20 M18 18V20",
	"rise": "M5 12L12 5L19 12 M12 5V20",
	"lower": "M5 12L12 19L19 12 M12 19V4",
	"add": "M12 3V21 M3 12H21",
	"split": "M3 12H9 M6 9L3 12L6 15 M15 12H21 M18 9L21 12L18 15 M12 4V8 M12 16V20",
	"negate": "M3 8H13 M8 3V13 M11 18H21",
	"menu": "M3 5.5H21 M3 12H21 M3 18.5H21",
	"view": "M12 2.2L21 7.1V16.9L12 21.8L3 16.9V7.1Z M3 7.1L12 12L21 7.1 M12 12V21.8",
	"fit": "M3 8V4Q3 3 4 3H8 M16 3H20Q21 3 21 4V8 M21 16V20Q21 21 20 21H16 M8 21H4Q3 21 3 20V16 M8 12H16 M12 8V16",
	"top": "M3 12A9 9 0 1 0 21 12A9 9 0 1 0 3 12Z M12 7L16 16L12 14L8 16Z",
	"save": "M5 3H16.5L21 7.5V19Q21 21 19 21H5Q3 21 3 19V5Q3 3 5 3Z M8 3V9H15V3 M7 21V14H17V21",
	"undo": "M8 4L3 9L8 14 M3 9H15C22.5 9 22.5 19.5 15 19.5H10",
	"redo": "M16 4L21 9L16 14 M21 9H9C1.5 9 1.5 19.5 9 19.5H14",
	"back": "M10.5 4.5L3 12L10.5 19.5 M3 12H21",
	"check": "M10.4 4.1Q12 1.3 13.6 4.1L21.35 17.7Q23 20.6 19.65 20.6H4.35Q1 20.6 2.65 17.7Z M12 9V13.2 M12 16.7V16.9",
	"layers": "M12 2.5L21.5 7L12 11.5L2.5 7Z M2.5 12L12 16.5L21.5 12 M2.5 17L12 21.5L21.5 17",
	"settings": "M3 6H6 M10 6H21 M3 12H14 M18 12H21 M3 18H8 M12 18H21 M6 6A2 2 0 1 0 10 6A2 2 0 1 0 6 6 M14 12A2 2 0 1 0 18 12A2 2 0 1 0 14 12 M8 18A2 2 0 1 0 12 18A2 2 0 1 0 8 18",
	"draw": "M3 21L4.5 15L16 3.5Q17.5 2 19 3.5L20.5 5Q22 6.5 20.5 8L9 19.5Z M13.5 6L18 10.5 M4.5 15L9 19.5",
	"link": "M9.6 8.4L13.3 4.7A4.25 4.25 0 1 1 19.3 10.7L15.6 14.4 M14.4 15.6L10.7 19.3A4.25 4.25 0 1 1 4.7 13.3L8.4 9.6 M8.6 15.4L15.4 8.6",
	"lanes": "M3 21L6.5 3 M21 21L17.5 3 M12 3V6 M12 10V13 M12 17V21",
	"lift": "M8 6L12 2L16 6 M12 2V9 M8 18L12 22L16 18 M12 15V22 M3 12H21",
	"nodes": "M6.5 16.7C13.5 16.7 10.5 7.3 17.5 7.3 M2 17A2.5 2.5 0 1 0 7 17A2.5 2.5 0 1 0 2 17 M17 7A2.5 2.5 0 1 0 22 7A2.5 2.5 0 1 0 17 7",
	"parallel": "M3 20C3 11 13 13 13 4 M11 20C11 11 21 13 21 4",
	"cancel": "M5 5L19 19 M19 5L5 19",
	"ok": "M3 12.3L9 18.3L21 5.8",
	"snap": "M4 4V13A8 8 0 0 0 20 13V4H15V13A3 3 0 0 1 9 13V4Z M4 9H9 M15 9H20",
	"pair": "M4 20Q10 12 4 4 M11 20Q17 12 11 4 M19 8V16 M15.5 12H22.5",
	"ramp": "M4 19V11Q4 5 11 5H20 M16 2L20 5L16 8 M4 14Q12 14 16 19",
	"ramp_auto": "M3 19C9 19 10 10 18 10H21 M17 7L21 10L17 13 M6 3Q6.5 6.5 10 7Q6.5 7.5 6 11Q5.5 7.5 2 7Q5.5 6.5 6 3Z",
	"direct": "M5 20V14Q5 6 14 6H20 M16 2.5L20 6L16 9.5",
	"loop": "M3 19H12A5.5 5.5 0 1 0 6.5 13.5V4 M3.5 7L6.5 4L9.5 7",
	"turbine": "M3 18C6 21 15 21 18 14C20 9 16 4 9 4H5 M8 1.5L5 4L8 6.5",
	"flyover": "M2 15H22 M4 19C7 7 17 7 20 19 M17 16L20 19L21 15",
	"ordinary": "M4 18L20 6 M4 18A2 2 0 1 0 4 17.9 M20 6A2 2 0 1 0 20 5.9",
	"rp_open": "M12 4A8 8 0 1 1 5.5 16.5 M12 1.5L15 4L12 6.5 M12 12A1.5 1.5 0 1 0 12 11.9",
	"rp_quad": "M12 3V9M12 15V21M3 12H9M15 12H21 M7 7L10 10M17 7L14 10M7 17L10 14M17 17L14 14",
	"rp_mirror": "M12 3V21 M8 8L3 12L8 16Z M16 8L21 12L16 16Z",
	"fork_split": "M12 21V13 M12 13L5 5 M12 13L19 5 M4 9V5H8 M20 9V5H16",
	"reverse_road": "M4 9H20 M16 5L20 9L16 13 M20 15H4 M8 11L4 15L8 19",
	"perspective": "M2 19L6 6H18L22 19Z M7 19L9 6 M17 19L15 6 M4 13H20",
	"fast_build": "M13 2L4 13H11L10 22L20 10H13Z",
	"elev_pop": "M8 7L12 3L16 7 M12 3V21 M8 17L12 21L16 17",
	"more_pop": "M5 12A1.5 1.5 0 1 0 5 12.1 M12 12A1.5 1.5 0 1 0 12 12.1 M19 12A1.5 1.5 0 1 0 19 12.1",
	"angle_snap": "M5 4V19H20 M5 13H11V19 M11 8A8 8 0 0 1 16 13",
	"insert_pt": "M3 16Q9 8 15 16 M18 4V12 M14 8H22",
	"builder": "M3 18L11 10Q14 7 18 7H21 M17 3L21 7L17 11 M4 20H14",
	"b_line": "M4 18L20 6 M4 18A1.5 1.5 0 1 0 4 17.9 M20 6A1.5 1.5 0 1 0 20 5.9",
	"b_corner": "M4 19Q4 7 18 7H21 M17 3L21 7L17 11",
	"b_arc": "M4 18A9 9 0 0 1 20 18",
	"b_ring": "M3 12A9 9 0 1 0 21 12A9 9 0 1 0 3 12Z M8 12A4 4 0 1 0 16 12A4 4 0 1 0 8 12Z",
	"net_studio": "M4 18C9 18 10 6 20 6 M4 18A2 2 0 1 0 4 17.9 M20 6A2 2 0 1 0 20 5.9 M12 12L18 18 M18 18A2 2 0 1 0 18 17.9",
	"ns_line": "M4 18L20 6 M4 18A1.5 1.5 0 1 0 4 17.9 M20 6A1.5 1.5 0 1 0 20 5.9",
	"ns_curve": "M4 19Q4 7 18 7H21 M17 3L21 7L17 11",
	"ns_arc": "M4 18A9 9 0 0 1 20 18",
	"ns_ring": "M3 12A9 9 0 1 0 21 12A9 9 0 1 0 3 12Z M8 12A4 4 0 1 0 16 12A4 4 0 1 0 8 12Z",
	"ns_move": "M12 3V21 M3 12H21 M9 6L12 3L15 6 M9 18L12 21L15 18 M6 9L3 12L6 15 M18 9L21 12L18 15",
	"ns_del": "M4 7H20 M9 7V4H15V7 M6 7L7 20H17L18 7 M10 11V17 M14 11V17",
	"ns_anarchy": "M12 3L20 20H4Z M12 9V14 M12 17V17.1",
	"ns_lanes": "M5 20L8 4 M19 20L16 4 M12 4V8 M12 11V15 M12 18V20",
	"ns_redo": "M16 4L21 9L16 14 M21 9H9C1.5 9 1.5 19.5 9 19.5H14",
	"b_lanes_pop": "M5 20L8 4 M19 20L16 4 M12 4V8 M12 11V15 M12 18V20",
	"b_break": "M4 12H9 M15 12H20 M10 5L14 19",
	"auto_link": "M3 19.5H8C15 19.5 12 12.5 18 12.5H21 M18 9.5L21 12.5L18 15.5 M8 2.5Q8.5 8.5 13.5 9Q8.5 9.5 8 15Q7.5 9.5 2.5 9Q7.5 8.5 8 2.5Z",
	"draw_settings": "M2.5 6H5 M9 6H21 M5 6A2 2 0 1 0 9 6A2 2 0 1 0 5 6 M3 20C13 20 11 11.5 21 11.5 M16 20H21V15",
	"fold": "M12 5L5 12L12 19 M20 5L13 12L20 19",
	"open": "M3 18V6Q3 4 5 4H10L12.5 7H18Q20 7 20 9 M3 18L6 11H22L19 19Q18.6 20 17.5 20H4Q2.5 20 3 18Z",
	"templates": "M4 3H9Q10 3 10 4V9Q10 10 9 10H4Q3 10 3 9V4Q3 3 4 3Z M15 3H20Q21 3 21 4V9Q21 10 20 10H15Q14 10 14 9V4Q14 3 15 3Z M4 14H9Q10 14 10 15V20Q10 21 9 21H4Q3 21 3 20V15Q3 14 4 14Z M14 17.5H21 M17.5 14V21",
}

static var _cache: Dictionary = {}

static func make(key: String, color: Color, size: int = 22) -> Texture2D:
	if not PATHS.has(key) or size < 1:
		return null
	var token := "%s.%s.%d" % [key, color.to_html(), size]
	if _cache.has(token):
		return _cache[token]
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">'
	svg += '<path fill="none" stroke="#%s" stroke-opacity="%.4f" stroke-width="1.95" stroke-linecap="round" stroke-linejoin="round" d="%s"/></svg>' % [color.to_html(false), color.a, PATHS[key]]
	var image := Image.new()
	if image.load_svg_from_string(svg, float(size) / 6.0) != OK:
		return null
	image.fix_alpha_edges()
	image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	texture.set_size_override(Vector2i(size, size))
	_cache[token] = texture
	return texture
