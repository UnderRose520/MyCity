extends "res://core/repeat_road.gd"
## The built-in direct/loop subclass intentionally requires refit=true.
## This adapter exposes the base's exact-anchor choice without changing it.
func choose_exact(ticket:int,book,source:int,target:int)->Dictionary:
	return super.choose(ticket,book,source,target,false)
