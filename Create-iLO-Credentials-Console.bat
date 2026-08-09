@echo off
setlocal

set "CRED_DIR=%LOCALAPPDATA%\HPE-iLO-Update"

echo ============================================================
echo HPE iLO Credential Setup
echo ============================================================
echo User: %USERDOMAIN%\%USERNAME%
echo Computer: %COMPUTERNAME%
echo Folder: %CRED_DIR%
echo.

if not exist "%CRED_DIR%" mkdir "%CRED_DIR%"

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference = 'Stop';" ^
  "$dir = Join-Path $env:LOCALAPPDATA 'HPE-iLO-Update';" ^
  "New-Item -Path $dir -ItemType Directory -Force | Out-Null;" ^
  "Write-Host '';" ^
  "Write-Host 'PRIMARY iLO credential';" ^
  "$primaryUser = Read-Host 'Primary iLO username';" ^
  "$primaryPassword = Read-Host 'Primary iLO password' -AsSecureString;" ^
  "$primaryCredential = [PSCredential]::new($primaryUser, $primaryPassword);" ^
  "$primaryCredential | Export-Clixml -LiteralPath (Join-Path $dir 'ilo-primary-credential.xml');" ^
  "Write-Host '';" ^
  "Write-Host 'SECONDARY iLO credential';" ^
  "$secondaryUser = Read-Host 'Secondary iLO username';" ^
  "$secondaryPassword = Read-Host 'Secondary iLO password' -AsSecureString;" ^
  "$secondaryCredential = [PSCredential]::new($secondaryUser, $secondaryPassword);" ^
  "$secondaryCredential | Export-Clixml -LiteralPath (Join-Path $dir 'ilo-secondary-credential.xml');" ^
  "Import-Clixml -LiteralPath (Join-Path $dir 'ilo-primary-credential.xml') | Out-Null;" ^
  "Import-Clixml -LiteralPath (Join-Path $dir 'ilo-secondary-credential.xml') | Out-Null;" ^
  "Write-Host '';" ^
  "Write-Host 'Credential files created and verified successfully.';" ^
  "Write-Host ('Location: ' + $dir);"

if errorlevel 1 (
    echo.
    echo FAILED to create or verify credential files.
    echo Run this BAT under the same Windows account that will run the update.
    pause
    exit /b 1
)

echo.
echo Credentials are encrypted for this Windows user and this computer.
echo Do not copy the XML files to another user account or computer.
echo.
pause
endlocal
