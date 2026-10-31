@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Build-App.ps1" %*
set "buildExitCode=%ERRORLEVEL%"
if not "%buildExitCode%"=="0" echo Build failed. See the error above.
pause
exit /b %buildExitCode%
