extends RefCounted
## Physical sections of the split_tail mesh. No route or solver state.
const Section = preload("res://core/section.gd")
const STEP := 2.5
const SHARED := 7
const TOL := 0.001


static func ends(roads: Array) -> Dictionary:
	var result := {}
	for road in roads:
		if road.has("fork_side"):
			result.get_or_add(road.get("source",""),{})[road.get("id","")] = road
	return result


static func edge(road: Dictionary, i: int, side: int, nominal: Vector3, bias := 0.0) -> Vector3:
	if road.get("fork_side",0)==-side:
		var seam = road.get("fork_seam")
		if seam is PackedVector3Array and i<seam.size() and seam[i].is_finite():
			return seam[i]+Vector3.UP*bias
	return nominal


static func _corner(road: Dictionary, i: int, sign_x: int) -> Vector3:
	var p: PackedVector3Array = road.points
	var right := (p[mini(i+1,p.size()-1)]-p[maxi(0,i-1)]).cross(Vector3.UP).normalized()
	var half: float = 1.0+1.8*road.lanes
	var shift := -half if sign_x<0 else 2.0+3.6*Section.count_at(road,i)-half
	return edge(road,i,sign_x,p[i]+right*shift)


static func _problem(road: Dictionary, other: String, index: int, code: String) -> Dictionary:
	var points: PackedVector3Array = road.points
	var pos := points[mini(index,points.size()-1)] if not points.is_empty() else Vector3.ZERO
	var seam = road.get("fork_seam")
	if seam is PackedVector3Array and index<seam.size() and seam[index].is_finite():
		pos = seam[index]
	return {"id":road.id,"other":other,"span":index,"pos":pos,"code":code}


# Check the declared pair even when a broken seam leaves an air gap and
# therefore produces no polygon intersection. Never repair the input here.
static func issue(host: Dictionary, children: Dictionary) -> Dictionary:
	if children.is_empty():
		return {}
	var values := children.values()
	var a: Dictionary = values[0]
	var parent: String = a.get("source","")
	if values.size()!=2 or host.is_empty() or host.get("id","")!=parent or not host.get("points") is PackedVector3Array or host.points.size()<2:
		return _problem(a,parent,0,"fork_pair")
	var b: Dictionary = values[1]
	if a.get("fork_side")==1:
		var swap := a
		a = b
		b = swap
	if a.get("fork_side")!=-1 or b.get("fork_side")!=1 or a.lanes+b.lanes!=host.lanes \
			or a.get("fork_first")!=1 or b.get("fork_first")!=a.lanes+1:
		return _problem(a,b.id,0,"fork_pair")
	var end: int = host.points.size()-1
	var delta: Vector3 = host.points[end]-host.points[end-1]
	var forward := Vector3(delta.x,0,delta.z)/maxf(Vector2(delta.x,delta.z).length(),0.000001)
	var axis := forward.cross(Vector3.UP)
	var expected: Vector3 = host.points[end]+axis*((a.lanes-host.lanes*0.5)*3.6)
	for road in [a,b]:
		var seam = road.get("fork_seam")
		if not seam is PackedVector3Array or seam.size()!=SHARED+1 or road.points.size()<=seam.size() \
				or road.get("source_t")!=1.0 or road.get("source_lane")!=0 or road.get("source")!=parent:
			return _problem(road,parent,0,"fork_pair")
		var s: int = road.fork_side
		if _corner(road,0,s).distance_to(_corner(host,end,s))>TOL:
			return _problem(road,parent,0,"fork_anchor")
		for i in seam.size():
			if not seam[i].is_finite() or absf(seam[i].y-road.points[i].y)>TOL:
				return _problem(road,parent,i,"fork_seam")
			var target: Vector3 = expected+(forward*(i*STEP)+Vector3.UP*(seam[i].y-expected.y))
			if target.distance_to(seam[i])>TOL:
				return _problem(road,parent,i,"fork_seam" if i else "fork_anchor")
	for i in a.fork_seam.size():
		# These are the very same authored vertices, so a split is an error
		# even if its size falls inside a lane-position tolerance.
		if a.fork_seam[i]!=b.fork_seam[i]:
			return _problem(a,b.id,i,"fork_seam")
	return {}


# Check only the candidate's local pair(s), including an ID replacement.
static func query_issues(groups: Dictionary, roads: Dictionary, candidate: Dictionary) -> Array:
	var id: String = candidate.id
	var old: Dictionary = roads.get(id,{})
	var keys := {}
	if groups.has(id): keys[id] = true
	if old.has("fork_side"): keys[old.get("source","")] = true
	if candidate.has("fork_side"): keys[candidate.get("source","")] = true
	# An ordinary ramp can start or end on either branch or the parent.
	# Validate only those groups. This grants no contact exemptions.
	for endpoint in ["source","target"]:
		var linked: String = candidate.get(endpoint,"")
		if linked.is_empty(): continue
		if groups.has(linked): keys[linked] = true
		var anchor: Dictionary = roads.get(linked,{})
		if anchor.has("fork_side"): keys[anchor.get("source","")] = true
	var errors := []
	for parent in keys:
		var children: Dictionary = groups.get(parent,{}).duplicate()
		children.erase(id)
		if candidate.has("fork_side") and candidate.get("source")==parent:
			children[id] = candidate
		var host: Dictionary = candidate if parent==id else roads.get(parent,{})
		var error := issue(host,children)
		if not error.is_empty():
			errors.append(error)
	return errors


# Prove separation of both projected quads by a shared line. The opposite
# edge must lie strictly inside its own half-plane. Only the specified
# inside edge (or the single opening corner) can touch the line.
static func _side(r: Dictionary, i: int, origin: Vector3, axis: Vector3, sign_x: int) -> bool:
	for n in [i,i+1]:
		var outer := (_corner(r,n,sign_x)-origin).dot(axis)*sign_x
		var inner := (_corner(r,n,-sign_x)-origin).dot(axis)*sign_x
		if not is_finite(inner) or not is_finite(outer) or outer<=TOL or inner < -TOL or (n>SHARED and inner<=TOL):
			return false
	return true


static func _anchor(r: Dictionary, i: int, host: Dictionary, j: int) -> bool:
	if i!=0 or j!=host.points.size()-2 or r.get("source")!=host.id:
		return false
	var p: Vector3 = host.points[-1]
	var axis: Vector3 = (p-host.points[-2]).cross(Vector3.UP).normalized()
	var forward := Vector3.UP.cross(axis)
	for sign_x in [-1,1]:
		var root := _corner(r,0,sign_x)
		if absf(root.y-p.y)>TOL or absf((root-p).dot(forward))>TOL:
			return false
		if (_corner(r,1,sign_x)-p).dot(forward)<=TOL or (_corner(host,j,sign_x)-p).dot(forward)>=-TOL:
			return false
	return true


static func touches(a: Dictionary, i: int, b: Dictionary, j: int) -> bool:
	if a.has("fork_side") and a.get("source")==b.id:
		return _anchor(a,i,b,j)
	if b.has("fork_side") and b.get("source")==a.id:
		return _anchor(b,j,a,i)
	if not a.has("fork_side") or not b.has("fork_side") or a.get("source")!=b.get("source") \
			or a.fork_side!=-b.fork_side or maxi(i,j)>SHARED or absi(i-j)>1:
		return false
	var seam = a.get("fork_seam")
	var other = b.get("fork_seam")
	if not seam is PackedVector3Array or seam.size()!=SHARED+1 or not other is PackedVector3Array or seam.size()!=other.size():
		return false
	# Only the common vertices of THIS pair may be shared. A fault further
	# along the seam must not generate contacts on the intact sections.
	for n in range(maxi(i,j),mini(mini(i,j)+1,SHARED)+1):
		if seam[n]!=other[n]: continue
		if absf(a.points[n].y-seam[n].y)>TOL or absf(b.points[n].y-seam[n].y)>TOL: continue
		for k in [n-1,n]:
			if k<0 or k>=SHARED: continue
			for line in [seam,other]:
				var axis: Vector3 = (line[k+1]-line[k]).cross(Vector3.UP).normalized()
				if _side(a,i,seam[n],axis,a.fork_side) and _side(b,j,seam[n],axis,b.fork_side):
					return true
	return false
