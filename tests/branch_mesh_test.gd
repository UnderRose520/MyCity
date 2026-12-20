extends SceneTree
## Read a persisted public-touch plan, never create or rewrite one.
const Book=preload("res://core/blueprint.gd")
const Roads=preload("res://view/roads.gd")
var passed:=0
var failed:=0

func expect(value:bool,description:String):
	if value:passed+=1
	else:
		failed+=1
		print("FAIL ",description)

func as_arrays(value):
	if value is Vector3:return [value.x,value.y,value.z]
	if value is Dictionary:
		var out={}
		for key in value:out[str(key)]=as_arrays(value[key])
		return out
	if value is Array or value is PackedVector3Array:
		var out=[]
		for item in value:out.append(as_arrays(item))
		return out
	return value

func read_quads(view,rd):
	var quads=[]
	for cell in view._parts[rd.id]:
		var owners=view._blocks[cell].keys()
		owners.sort()
		for kind in [0,1,2]:
			var batch=view._parts[rd.id][cell][kind]
			var count=batch.vertices.size()
			if count==0:continue
			var offset=0
			for key in owners:
				if key==rd.id:break
				offset+=view._blocks[cell][key][kind].vertices.size()
			var arr=view._nodes[cell][kind].mesh.surface_get_arrays(0)
			var v=arr[Mesh.ARRAY_VERTEX]
			var indices=arr[Mesh.ARRAY_INDEX]
			expect(v.slice(offset,offset+count)==batch.vertices and indices==Roads.Batch.pattern.slice(0,indices.size()),"Uploaded vertices and 021/032 triangles")
			for i in range(0,count,4):
				var ink=batch.colors[i].to_html(false)
				if ink in ["414b55","38414b","dde0d9","f5f2df","b9bcb6","728590"]:
					quads.append([kind,ink,v.slice(offset+i,offset+i+4)])
	return quads

func _initialize():
	var args=OS.get_cmdline_user_args()
	if args.size()!=1 or not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var root_dir=ProjectSettings.globalize_path(args[0]).simplify_path()
	if not root_dir.replace("\\","/").contains("/.local/qa/") or not DirAccess.dir_exists_absolute(root_dir):
		quit(2)
		return
	var n=0
	for file in DirAccess.get_files_at(root_dir):
		if not file.ends_with("_plan.json"):continue
		var raw=FileAccess.get_file_as_string(root_dir.path_join(file))
		var book=Book.new()
		var loaded=book.load_json(raw)
		expect(loaded,"Read saved plan "+file)
		if not loaded:continue
		book.generate()
		expect(book.roads.size()==3,"Two exits and a host")
		var view=Roads.new()
		view.rebuild(book.roads)
		var result={"roads":[],"quads":{},"sha256":raw.sha256_text()}
		for rd in book.roads:
			result.roads.append({"id":rd.id,"lanes":rd.lanes,"points":rd.points,"mouths":rd.get("mouths",[])})
			result.quads[rd.id]=read_quads(view,rd)
		view.free()
		var out=FileAccess.open(root_dir.path_join(file.trim_suffix("_plan.json")+"_mesh.json"),FileAccess.WRITE)
		out.store_string(JSON.stringify(as_arrays(result),"",true,true))
		out.close()
		n+=1
	expect(n>0,"At least one plan")
	print("branch_mesh_test passed=",passed," failed=",failed," inputs=",n)
	quit(mini(1,failed))
