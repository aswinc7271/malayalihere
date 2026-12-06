@echo off
REM Starts the multi-agent analyst and restarts it if it ever exits.
REM Put a shortcut to this file in shell:startup so it starts with Windows.
cd /d "%~dp0"
if not exist config.json copy config.example.json config.json
:loop
python -m flip_agents --config config.json
echo Agent loop exited - restarting in 10 seconds...
timeout /t 10 /nobreak >nul
goto loop
