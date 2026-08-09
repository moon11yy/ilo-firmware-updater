@echo off
setlocal

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%Update-iLO4.ps1"
set "CRED_DIR=%LOCALAPPDATA%\HPE-iLO-Update"

if not exist "%PS_SCRIPT%" (
    echo ERROR: Update-iLO4.ps1.ps1 was not found:
    echo %PS_SCRIPT%
    pause
    exit /b 1
)

if not exist "%CRED_DIR%\ilo-primary-credential.xml" (
    echo ERROR: Primary credential file was not found:
    echo %CRED_DIR%\ilo-primary-credential.xml
    echo.
    echo Run Create-iLO-Credentials.bat first.
    pause
    exit /b 1
)

if not exist "%CRED_DIR%\ilo-secondary-credential.xml" (
    echo ERROR: Secondary credential file was not found:
    echo %CRED_DIR%\ilo-secondary-credential.xml
    echo.
    echo Run Create-iLO-Credentials.bat first.
    pause
    exit /b 1
)

if not exist "%SCRIPT_DIR%ilos.txt" (
    echo ERROR: ilos.txt was not found:
    echo %SCRIPT_DIR%ilos.txt
    pause
    exit /b 1
)

set "ILO_CREDENTIAL_DIR=%CRED_DIR%"

echo Starting HPE iLO update...
echo Script folder: %SCRIPT_DIR%
echo Credential folder: %CRED_DIR%
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%"

set "EXIT_CODE=%ERRORLEVEL%"

echo.
if not "%EXIT_CODE%"=="0" (
    echo Update script finished with exit code %EXIT_CODE%.
) else (
    echo Update script finished.
)

pause
endlocal
exit /b %EXIT_CODE%
