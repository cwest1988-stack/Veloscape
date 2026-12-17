@echo off
setlocal
cd /d "%~dp0"
echo.
echo  ===  Veloscape setup  ===
echo.

rem --- Python -------------------------------------------------------------
set "PY="
where py >nul 2>nul && set "PY=py -3"
if not defined PY ( where python >nul 2>nul && set "PY=python" )
if not defined PY (
  echo Python 3.10 or newer is needed.
  echo Install it from https://www.python.org/downloads/  ^(tick "Add python.exe to PATH"^)
  echo or run:   winget install Python.Python.3.12
  pause
  exit /b 1
)
if not exist ".venv\Scripts\python.exe" (
  echo Creating Python environment...
  %PY% -m venv .venv || goto :fail
)
set "VPY=.venv\Scripts\python.exe"
"%VPY%" -m pip install --upgrade pip >nul
echo Installing Python packages...
"%VPY%" -m pip install -r requirements.txt || goto :fail

rem --- Godot ---------------------------------------------------------------
if not exist "tools\godot\Godot_v4.7.2-stable_win64.exe" (
  echo Downloading Godot 4.7.2 ^(free, open source, ~70 MB^)...
  powershell -NoProfile -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; Invoke-WebRequest -Uri 'https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_win64.exe.zip' -OutFile 'tools\godot.zip'; Expand-Archive -Force 'tools\godot.zip' 'tools\godot'; Remove-Item 'tools\godot.zip'" || goto :fail
)

rem --- Free CC0 textures and models ---------------------------------------
echo Downloading free CC0 textures and models ^(ambientCG, Poly Haven^)...
"%VPY%" tools\fetch_assets.py || echo   ^(some assets failed - the game still runs with fallbacks^)

rem --- Sample world ----------------------------------------------------------
if not exist "worlds\sample-peak-loop\world.json" (
  echo Building the sample route ^(downloads real terrain + OpenStreetMap, 1-2 minutes^)...
  "%VPY%" builder\build_world.py worlds_src\sample_peak_loop.gpx || goto :fail
)

echo Preparing the game project...
"tools\godot\Godot_v4.7.2-stable_win64_console.exe" --headless --path game_hd2d --import >nul 2>nul

echo.
echo  Setup complete.  Double-click Veloscape.bat to ride.
echo.
pause
exit /b 0

:fail
echo.
echo  Setup failed - see the messages above.
pause
exit /b 1
