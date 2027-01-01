@echo off
REM One-click: open an interactive root shell on the clone (requires rootd already deployed).
setlocal
set "ADB=C:\Users\Keira\Desktop\platform-tools\adb.exe"
if not exist "%ADB%" set "ADB=C:\Program Files\BlueStacks_nxt\HD-Adb.exe"
set "SERIAL=%~1"
if "%SERIAL%"=="" set "SERIAL=127.0.0.1:5595"
"%ADB%" connect %SERIAL% >nul 2>&1
"%ADB%" -s %SERIAL% shell "if [ -u /data/local/tmp/rootd ]; then exec /data/local/tmp/rootd -s; else echo 'rootd not deployed - run deploy-root.bat first'; fi"
