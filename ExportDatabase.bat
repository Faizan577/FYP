@echo off
setlocal
set "ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe"
set "OUTPUT=%USERPROFILE%\Desktop\baghbani_users_%RANDOM%.db"
set "TEMP_OUTPUT=%OUTPUT%.tmp"

if not exist "%ADB%" (
  echo Android Debug Bridge was not found.
  pause
  exit /b 1
)

"%ADB%" get-state >nul 2>&1
if errorlevel 1 (
  echo Connect your phone by USB and allow USB debugging.
  pause
  exit /b 1
)

"%ADB%" shell am force-stop com.baghbani.baghbani
"%ADB%" exec-out run-as com.baghbani.baghbani cat databases/baghbani_users.db > "%TEMP_OUTPUT%"
if errorlevel 1 (
  del "%TEMP_OUTPUT%" >nul 2>&1
  echo Export failed. Make sure the debug app is installed on the phone.
  pause
  exit /b 1
)

move /Y "%TEMP_OUTPUT%" "%OUTPUT%" >nul
if errorlevel 1 (
  echo Could not save the export to your Desktop.
  pause
  exit /b 1
)

echo Export complete: %OUTPUT%
pause
