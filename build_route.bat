@echo off
rem Drag a .gpx file onto this to build a world (or use "Import GPX" in the game).
cd /d "%~dp0"
if "%~1"=="" (
  echo Drag a GPX file onto build_route.bat
  pause
  exit /b 1
)
".venv\Scripts\python.exe" builder\build_world.py "%~1"
pause
