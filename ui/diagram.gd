extends Control

var tracks:Array=[]
var active:=false

func configure(roads:Array, selected:bool):
	active=selected
	mouse_filter=MOUSE_FILTER_IGNORE
	if roads.is_empty():return
	var half:=1.0
	for r in roads:
		var line = PackedVector2Array()
		for p in r.points:
			half=maxf(half,maxf(absf(p.x),absf(p.z)))
			line.append(Vector2(p.x,p.z))
		tracks.append([line,r.role=="main"])
	for entry in tracks:
		for i in entry[0].size():
			entry[0][i]/=half

func _draw():
	var col = Color("69e3bb") if active else Color("9cbac0")
	var center = size*0.5
	if tracks.is_empty():
		draw_line(center-Vector2(12,0),center+Vector2(12,0),col,2,true)
		draw_line(center-Vector2(0,12),center+Vector2(0,12),col,2,true)
		return
	for entry in tracks:
		var line = PackedVector2Array()
		for p in entry[0]:
			line.append(center+p.rotated(-0.14)*minf(size.x,size.y)*0.48)
		draw_polyline(line,Color("eef9f7") if entry[1] else col,1.65 if entry[1] else 1.45,true)
