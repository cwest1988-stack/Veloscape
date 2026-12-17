@echo off
cd /d "%~dp0"
if not exist "tools\godot\Godot_v4.7.2-stable_win64.exe" (
  echo Run setup.bat first.
  pause
  exit /b 1
)
if not exist "game_hd2d\.godot" (
  "tools\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path game_hd2d --import >nul 2>nul
)
start "" "tools\godot\Godot_v4.7.2-stable_win64.exe" --path game_hd2d
