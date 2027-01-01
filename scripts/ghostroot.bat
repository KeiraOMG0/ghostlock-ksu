@echo off
REM One-click full root for BlueStacks Pie64_4 (launches ghostroot.sh via Git Bash).
REM Double-click me after the instance is running. Pass --zygisk for Zygisk+LSPosed.
setlocal
set "SH=%~dp0ghostroot.sh"
set "BASH="
if exist "C:\Program Files\Git\bin\bash.exe" set "BASH=C:\Program Files\Git\bin\bash.exe"
if not defined BASH if exist "%LOCALAPPDATA%\Programs\Git\bin\bash.exe" set "BASH=%LOCALAPPDATA%\Programs\Git\bin\bash.exe"
if not defined BASH (
  where wsl >nul 2>&1 && ( for /f "delims=" %%P in ('wsl wslpath -a "%SH%"') do wsl bash "%%P" %* ) || ( echo [!] Need Git Bash or WSL. & pause )
  goto :eof
)
"%BASH%" -lc "'%SH%' %*"
pause
