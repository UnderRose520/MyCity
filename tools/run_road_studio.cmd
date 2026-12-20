@echo off
rem Launch the new road engine (Road Studio). Set P1_GODOT to override the engine path.
set GODOT=%P1_GODOT%
if "%GODOT%"=="" set GODOT=E:\Godot\Godot_v4.7.2-stable_win64.exe
"%GODOT%" --path "%~dp0.." res://road/app/road_studio.tscn
