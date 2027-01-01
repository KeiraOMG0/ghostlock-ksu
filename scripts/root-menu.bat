@echo off
REM ============================================================================
REM  GhostLock root control menu - launcher for root-menu.sh (bash edition)
REM  Finds Git Bash and runs the .sh. Falls back to WSL if Git Bash is absent.
REM ============================================================================
setlocal

set "SH=%~dp0root-menu.sh"

REM 1) Git Bash (preferred)
set "BASH="
if exist "C:\Program Files\Git\bin\bash.exe" set "BASH=C:\Program Files\Git\bin\bash.exe"
if not defined BASH if exist "C:\Program Files (x86)\Git\bin\bash.exe" set "BASH=C:\Program Files (x86)\Git\bin\bash.exe"
if not defined BASH if exist "%LOCALAPPDATA%\Programs\Git\bin\bash.exe" set "BASH=%LOCALAPPDATA%\Programs\Git\bin\bash.exe"

if defined BASH (
  "%BASH%" -lc "'%SH%'"
  goto :eof
)

REM 2) WSL fallback
where wsl >nul 2>&1
if %errorlevel%==0 (
  for /f "usebackq delims=" %%P in (`wsl wslpath -a "%SH%"`) do set "WPATH=%%P"
  wsl bash "!WPATH!"
  goto :eof
)

echo [!] Neither Git Bash nor WSL found.
echo     Install Git for Windows (gives Git Bash) or enable WSL, then re-run.
pause
