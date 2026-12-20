extends SceneTree
const Book=preload("res://core/blueprint.gd")
const Roads=preload("res://view/roads.gd")
var qa:String


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var dir:=OS.get_environment("CURB_OUTPUT").replace("\\","/").simplify_path()
	if not dir.contains("/.local/qa/") or not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	qa=dir
	var labels:=["formal","gentle","gentle_flip","new","slope"]
	var rows:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(qa.path_join("cases.json")))
	var sub:=SubViewport.new()
	sub.size=Vector2i(672,600)
	sub.msaa_3d=Viewport.MSAA_4X
	sub.render_target_update_mode=SubViewport.UPDATE_DISABLED
	root.add_child(sub)
	var camera:=Camera3D.new()
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	sub.add_child(camera)
	var env:=Environment.new()
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color("67926c")
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color=Color.WHITE
	env.ambient_light_energy=0.65
	camera.environment=env
	var sun:=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-45,-41,0)
	sun.light_energy=0.82
	sub.add_child(sun)
	for key in labels.slice(1):
		var book:=Book.new()
		if not book.load_json(JSON.stringify(rows[key].input,"",true,true)):
			quit(3)
			return
		book.generate()
		var view:=Roads.new()
		view.rebuild(book.roads)
		sub.add_child(view)
		for id in rows[key].quads:
			var i:=0
			for cell in view._parts[id]:
				for kind in [0,1,2]:
					var batch=view._parts[id][cell][kind]
					for j in range(0,batch.vertices.size(),4):
						var q:Array=rows[key].quads[id][i]
						for k in 4:
							var v:Array=q[2][k]
							if batch.vertices[j+k].distance_to(Vector3(v[0],v[1],v[2]))>0.00001:
								print("mismatch ",id," ",i)
								quit(4)
								return
						i+=1
			if i!=rows[key].quads[id].size():
				quit(5)
				return
		var shots:={}
		var centers:=[]
		var ahead:Vector3
		for rd in rows[key if key!="old" else "new"].roads:
			for c in rd.get("mouths",[]):
				var edge:=Vector3(c.edge[0],c.edge[1],c.edge[2])
				var side:="left" if c.side<0 else "right"
				ahead=Vector3(c.forward[0],0,c.forward[2]).normalized()
				var n:=Vector3(c.normal[0],0,c.normal[2])
				var front:Vector3=edge+ahead*c.open
				var nose:Vector3=edge+ahead*c.close
				centers.append(front)
				centers.append(nose)
				shots[side+"_open"]=[front+ahead*1.3,-ahead*.48+Vector3.UP+n*.46,9.0]
				shots[side+"_nose"]=[nose+ahead*0.9,-ahead*.52+Vector3.UP-n*.14,9.6]
				shots[side+"_detail"]=[nose+ahead*1.1,Vector3.UP,6.5]
		var mid:=Vector3.ZERO
		for v in centers:mid+=v*0.25
		var wide:float=centers[0].distance_to(centers[1])+29
		shots.top=[mid,Vector3.UP,wide]
		shots.angle=[mid,Vector3.UP-ahead*.65+ahead.cross(Vector3.UP)*.48,wide*.93]
		for shot in shots:
			var cfg:Array=shots[shot]
			camera.size=cfg[2]
			camera.transform=Transform3D(Basis.looking_at(-cfg[1],ahead),cfg[0]+cfg[1]*70.0)
			sub.render_target_update_mode=SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			var im:=sub.get_texture().get_image()
			var path:=qa.path_join(labels[0]+"_"+key+"_"+shot+".png")
			if im.save_png(path)!=OK:
				quit(6)
				return
		print("matched ",key," shots=",shots.size())
		view.free()
	print("curb_camera_test failed=0")
	quit(0)

