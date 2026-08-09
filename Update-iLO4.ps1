#Requires -Version 5.1

# ============================================================
# HPE iLO 5 Bulk Firmware Update
#
# Required files in the same folder:
#   Update-iLO.ps1
#   ilos.txt
#   ilo5_321.bin
#   ilo-primary-credential.xml
#   ilo-secondary-credential.xml
#
# The script:
#   1. Reads all iLO addresses from ilos.txt
#   2. Tries the primary credential
#   3. Tries the secondary credential only after unauthorized login
#   4. Uploads the local iLO firmware through Redfish HttpPushUri
#   5. Starts the firmware flash
#   6. Creates a CSV results file
# ============================================================

$ErrorActionPreference = 'Stop'

# ------------------------------------------------------------
# Files relative to the script folder
# ------------------------------------------------------------

$BasePath = $PSScriptRoot

$FirmwarePath = Join-Path $BasePath 'ilo4_282.bin'
$IloListPath  = Join-Path $BasePath 'ilos.txt'
$TargetFirmwareVersion = '2.82'

$CredentialBasePath = if ($env:ILO_CREDENTIAL_DIR) {
    $env:ILO_CREDENTIAL_DIR
}
else {
    Join-Path $env:LOCALAPPDATA 'HPE-iLO-Update'
}

$CredentialFiles = @(
    (Join-Path $CredentialBasePath 'ilo-primary-credential.xml'),
    (Join-Path $CredentialBasePath 'ilo-secondary-credential.xml')
)

$Timestamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$ResultsPath = Join-Path $BasePath "ilo-update-results-$Timestamp.csv"

# Time between starting updates on different iLOs
$DelayBetweenServersSeconds = 15

# ------------------------------------------------------------
# Validate files
# ------------------------------------------------------------

Write-Host ''
Write-Host 'HPE iLO Bulk Firmware Update'
Write-Host "Working folder: $BasePath"
Write-Host ''

if (-not (Test-Path -LiteralPath $FirmwarePath -PathType Leaf)) {
    throw "Firmware file was not found: $FirmwarePath"
}

if (-not (Test-Path -LiteralPath $IloListPath -PathType Leaf)) {
    throw "iLO list was not found: $IloListPath"
}

foreach ($CredentialFile in $CredentialFiles) {
    if (-not (Test-Path -LiteralPath $CredentialFile -PathType Leaf)) {
        throw "Credential file was not found: $CredentialFile"
    }
}

if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) {
    throw 'curl.exe was not found on this computer.'
}

# ------------------------------------------------------------
# Import encrypted credentials
# ------------------------------------------------------------

$Credentials = foreach ($CredentialFile in $CredentialFiles) {
    try {
        $ImportedCredential = Import-Clixml -LiteralPath $CredentialFile

        if ($ImportedCredential -isnot [System.Management.Automation.PSCredential]) {
            throw 'The file does not contain a valid PSCredential object.'
        }

        $ImportedCredential
    }
    catch {
        throw "Could not import credential file '$CredentialFile'. $($_.Exception.Message)"
    }
}

Write-Host "Loaded $($Credentials.Count) encrypted credential file(s)."

# ------------------------------------------------------------
# Read iLO list
# ------------------------------------------------------------

$IloList = Get-Content -LiteralPath $IloListPath |
    ForEach-Object {
        $_.Trim()
    } |
    Where-Object {
        $_ -and -not $_.StartsWith('#')
    }

if (-not $IloList) {
    throw "No iLO addresses were found in: $IloListPath"
}

Write-Host "Loaded $($IloList.Count) iLO address(es)."
Write-Host "Firmware: $FirmwarePath"
Write-Host ''

$Results = @()
$ServerNumber = 0

# ------------------------------------------------------------
# Process every iLO
# ------------------------------------------------------------

foreach ($IloEntry in $IloList) {

    $ServerNumber++

    # Allow entries such as:
    # 10.20.30.101
    # https://10.20.30.101/
    $Ilo = $IloEntry `
        -replace '^https?://', ''

    $Ilo = $Ilo.TrimEnd('/')

    Write-Host ''
    Write-Host '============================================================'
    Write-Host "[$ServerNumber/$($IloList.Count)] Processing iLO: $Ilo"
    Write-Host '============================================================'

    $SessionHeaders  = [IO.Path]::GetTempFileName()
    $SessionResponse = [IO.Path]::GetTempFileName()
    $SessionPayload  = [IO.Path]::GetTempFileName()
    $UploadResponse  = [IO.Path]::GetTempFileName()

    $Token           = $null
    $SessionLocation = $null
    $SessionCreated  = $false
    $SuccessfulUser  = $null
    $Password        = $null
	$DetectedIlo     = $null

    try {
        # ----------------------------------------------------
        # 1. Create Redfish session
        # ----------------------------------------------------

        for (
            $CredentialIndex = 0;
            $CredentialIndex -lt $Credentials.Count;
            $CredentialIndex++
        ) {
            $CredentialNumber = $CredentialIndex + 1
            $Credential       = $Credentials[$CredentialIndex]
            $Username         = $Credential.UserName
            $Password         = $Credential.GetNetworkCredential().Password

            $LoginJson = @{
                UserName = $Username
                Password = $Password
            } | ConvertTo-Json -Compress

            [IO.File]::WriteAllText(
                $SessionPayload,
                $LoginJson,
                [Text.UTF8Encoding]::new($false)
            )

            Clear-Content -LiteralPath $SessionHeaders `
                -ErrorAction SilentlyContinue

            Clear-Content -LiteralPath $SessionResponse `
                -ErrorAction SilentlyContinue

            Write-Host "[$Ilo] Trying credential $CredentialNumber with user '$Username'..."

            $SessionCode = & curl.exe `
                --silent `
                --show-error `
                --insecure `
                --connect-timeout 20 `
                --dump-header $SessionHeaders `
                --output $SessionResponse `
                --write-out '%{http_code}' `
                --request POST `
                --header 'Content-Type: application/json' `
                --header 'OData-Version: 4.0' `
                --data-binary "@$SessionPayload" `
                "https://$Ilo/redfish/v1/SessionService/Sessions/"

            $CurlExitCode = $LASTEXITCODE

            $SessionResponseBody = Get-Content `
                -LiteralPath $SessionResponse `
                -Raw `
                -ErrorAction SilentlyContinue

            if ($CurlExitCode -ne 0) {
                throw "Connection to iLO failed. curl exit code: $CurlExitCode"
            }

            if ($SessionCode -in @('200', '201')) {

                $ReturnedHeaders = Get-Content `
                    -LiteralPath $SessionHeaders

                $TokenLine = $ReturnedHeaders |
                    Where-Object {
                        $_ -match '^X-Auth-Token:'
                    } |
                    Select-Object -First 1

                $LocationLine = $ReturnedHeaders |
                    Where-Object {
                        $_ -match '^Location:'
                    } |
                    Select-Object -First 1

                if (-not $TokenLine) {
                    throw 'The iLO did not return an X-Auth-Token.'
                }

                $Token = (
                    $TokenLine -replace '^X-Auth-Token:\s*', ''
                ).Trim()

                if ($LocationLine) {
                    $SessionLocation = (
                        $LocationLine -replace '^Location:\s*', ''
                    ).Trim()
                }

                $SessionCreated = $true
                $SuccessfulUser = $Username
                $Password       = $null

                Write-Host "[$Ilo] Login successful with credential $CredentialNumber."
                break
            }

            if ($SessionResponseBody -match 'UnauthorizedLoginAttempt') {
                Write-Host "[$Ilo] Credential $CredentialNumber was rejected."

                $Password = $null

                if ($CredentialNumber -lt $Credentials.Count) {
                    Write-Host "[$Ilo] Trying the next saved credential..."
                    Start-Sleep -Seconds 2
                    continue
                }

                break
            }

            throw "Session creation failed. HTTP $SessionCode`n$SessionResponseBody"
        }

        $Password = $null

        if (-not $SessionCreated) {
            throw 'All saved iLO credentials were rejected.'
        }

# ----------------------------------------------------
# 2. Detect iLO generation
# ----------------------------------------------------

Write-Host "[$Ilo] Detecting iLO generation..."

$ManagerRaw = & curl.exe `
    --silent `
    --show-error `
    --insecure `
    --connect-timeout 20 `
    --header "X-Auth-Token: $Token" `
    "https://$Ilo/redfish/v1/Managers/1/"

$ManagerCurlExitCode = $LASTEXITCODE

if ($ManagerCurlExitCode -ne 0) {
    throw "Failed to retrieve iLO Manager information. curl exit code: $ManagerCurlExitCode"
}

if ([string]::IsNullOrWhiteSpace($ManagerRaw)) {
    throw 'The iLO returned an empty Manager response.'
}

try {
    $ManagerInfo = $ManagerRaw | ConvertFrom-Json
}
catch {
    throw "The Manager response was not valid JSON.`n$ManagerRaw"
}

$ManagerModel = [string]$ManagerInfo.Model
$ManagerName  = [string]$ManagerInfo.Name

# iLO 4 can return the firmware version in different properties,
# depending on its firmware/API version.
$FirmwareVersion = ''

if (-not [string]::IsNullOrWhiteSpace(
        [string]$ManagerInfo.FirmwareVersion
    )) {

    $FirmwareVersion = [string]$ManagerInfo.FirmwareVersion
}
elseif (
    $ManagerInfo.Firmware -and
    $ManagerInfo.Firmware.Current -and
    $ManagerInfo.Firmware.Current.VersionString
) {
    $FirmwareVersion = [string](
        $ManagerInfo.Firmware.Current.VersionString
    )
}
elseif (
    $ManagerInfo.Oem -and
    $ManagerInfo.Oem.Hp -and
    $ManagerInfo.Oem.Hp.Firmware -and
    $ManagerInfo.Oem.Hp.Firmware.Current -and
    $ManagerInfo.Oem.Hp.Firmware.Current.VersionString
) {
    $FirmwareVersion = [string](
        $ManagerInfo.Oem.Hp.Firmware.Current.VersionString
    )
}

$DetectionText = "$ManagerModel $ManagerName $FirmwareVersion"

if ($DetectionText -match '(?i)iLO\s*4') {
    $DetectedIlo = 'iLO 4'

    Write-Host "[$Ilo] Detected: iLO 4"
    Write-Host "[$Ilo] Current firmware: $FirmwareVersion"

    # Supported examples:
    # iLO 4 v2.82
    # iLO 4 2.82
    # v2.82
    # 2.82
    $NormalizedCurrentVersion = (
        $FirmwareVersion `
            -replace '(?i)^iLO\s*4\s*', '' `
            -replace '(?i)^v', ''
    ).Trim()

    if ([string]::IsNullOrWhiteSpace($NormalizedCurrentVersion)) {
        Write-Host "[$Ilo] SKIPPED: Could not determine the current iLO 4 firmware version."

        $Results += [PSCustomObject]@{
            IloAddress = $Ilo
            IloType    = $DetectedIlo
            User       = $SuccessfulUser
            Status     = 'SKIPPED'
            HttpCode   = ''
            Details    = 'Could not determine current iLO 4 firmware version'
            Time       = Get-Date
        }

        continue
    }

    if ($NormalizedCurrentVersion -eq $TargetFirmwareVersion) {
        Write-Host "[$Ilo] SKIPPED: Firmware $TargetFirmwareVersion is already installed."

        $Results += [PSCustomObject]@{
            IloAddress = $Ilo
            IloType    = $DetectedIlo
            User       = $SuccessfulUser
            Status     = 'SKIPPED'
            HttpCode   = ''
            Details    = "Firmware $TargetFirmwareVersion is already installed"
            Time       = Get-Date
        }

        continue
    }

    Write-Host "[$Ilo] Firmware update required: $NormalizedCurrentVersion -> $TargetFirmwareVersion"
}
elseif ($DetectionText -match '(?i)iLO\s*5') {
    $DetectedIlo = 'iLO 5'

    Write-Host "[$Ilo] SKIPPED: Detected iLO 5. This script supports iLO 4 only."

    $Results += [PSCustomObject]@{
        IloAddress = $Ilo
        IloType    = $DetectedIlo
        User       = $SuccessfulUser
        Status     = 'SKIPPED'
        HttpCode   = ''
        Details    = "Detected iLO 5; current firmware: $FirmwareVersion"
        Time       = Get-Date
    }

    continue
}
elseif ($DetectionText -match '(?i)iLO\s*6') {
    $DetectedIlo = 'iLO 6'

    Write-Host "[$Ilo] SKIPPED: Detected iLO 6. This script supports iLO 4 only."

    $Results += [PSCustomObject]@{
        IloAddress = $Ilo
        IloType    = $DetectedIlo
        User       = $SuccessfulUser
        Status     = 'SKIPPED'
        HttpCode   = ''
        Details    = "Detected iLO 6; current firmware: $FirmwareVersion"
        Time       = Get-Date
    }

    continue
}
else {
    $DetectedIlo = 'Unknown'

    Write-Host "[$Ilo] SKIPPED: Could not confirm that this is iLO 4."
    Write-Host "[$Ilo] Model: $ManagerModel"
    Write-Host "[$Ilo] Name: $ManagerName"
    Write-Host "[$Ilo] Firmware: $FirmwareVersion"

    $Results += [PSCustomObject]@{
        IloAddress = $Ilo
        IloType    = $DetectedIlo
        User       = $SuccessfulUser
        Status     = 'SKIPPED'
        HttpCode   = ''
        Details    = "Could not identify iLO generation. Model='$ManagerModel'; Name='$ManagerName'; Firmware='$FirmwareVersion'"
        Time       = Get-Date
    }

    continue
}

# ----------------------------------------------------
# 3. Retrieve UpdateService and HttpPushUri
# ----------------------------------------------------

Write-Host "[$Ilo] Retrieving Redfish UpdateService..."

        $UpdateServiceRaw = & curl.exe `
            --silent `
            --show-error `
            --insecure `
            --connect-timeout 20 `
            --header "X-Auth-Token: $Token" `
            "https://$Ilo/redfish/v1/UpdateService/"

        if ($LASTEXITCODE -ne 0) {
            throw 'Failed to retrieve the iLO UpdateService.'
        }

        if ([string]::IsNullOrWhiteSpace($UpdateServiceRaw)) {
            throw 'The iLO returned an empty UpdateService response.'
        }

        try {
            $UpdateService = $UpdateServiceRaw | ConvertFrom-Json
        }
        catch {
            throw "The UpdateService response was not valid JSON.`n$UpdateServiceRaw"
        }

        $HttpPushUri = $UpdateService.HttpPushUri

        if ([string]::IsNullOrWhiteSpace($HttpPushUri)) {
            throw 'HttpPushUri was not returned by this iLO.'
        }

        if ($HttpPushUri -match '^https?://') {
            $UploadUrl = $HttpPushUri
        }
        else {
            $UploadUrl = "https://$Ilo$HttpPushUri"
        }

        Write-Host "[$Ilo] Upload endpoint: $UploadUrl"

        # UpdateRepository=false:
        # Do not retain another copy in the iLO repository.
        #
        # UpdateTarget=true:
        # Start flashing the target after upload.
        $Parameters = '{"UpdateRepository":false,"UpdateTarget":true,"ETag":"atag","Section":0}'

        # ----------------------------------------------------
        # 3. Upload firmware
        # ----------------------------------------------------

        Write-Host "[$Ilo] Uploading firmware..."
        Write-Host "[$Ilo] Do not reset iLO or interrupt server power."

        $UploadCode = & curl.exe `
            --silent `
            --show-error `
            --insecure `
            --connect-timeout 20 `
            --max-time 900 `
            --output $UploadResponse `
            --write-out '%{http_code}' `
            --header 'Accept: application/json' `
            --header 'Expect:' `
            --header 'OData-Version: 4.0' `
            --header "X-Auth-Token: $Token" `
            --header "Cookie: sessionKey=$Token" `
            --form "sessionKey=$Token" `
            --form "parameters=$Parameters" `
            --form "file=@$FirmwarePath;type=application/octet-stream" `
            $UploadUrl

        $UploadCurlExitCode = $LASTEXITCODE

        $UploadResponseBody = Get-Content `
            -LiteralPath $UploadResponse `
            -Raw `
            -ErrorAction SilentlyContinue

        if ($UploadCurlExitCode -ne 0) {
            throw "Firmware upload failed. curl exit code: $UploadCurlExitCode"
        }

        if ($UploadCode -in @('200', '201', '202')) {
            Write-Host "[$Ilo] Firmware upload accepted. HTTP $UploadCode"
            Write-Host "[$Ilo] Firmware flashing has started."

            $Results += [PSCustomObject]@{
				IloAddress = $Ilo
				IloType    = $DetectedIlo
				User       = $SuccessfulUser
				Status     = 'UPDATE STARTED'
                HttpCode   = $UploadCode
                Details    = 'Firmware upload accepted; check iLO for completion'
                Time       = Get-Date
            }
        }
        else {
            throw "Firmware upload failed. HTTP $UploadCode`n$UploadResponseBody"
        }
    }
    catch {
        $FailureMessage = $_.Exception.Message

        Write-Host "[$Ilo] FAILED: $FailureMessage"

        $Results += [PSCustomObject]@{
            IloAddress = $Ilo
			IloType    = $DetectedIlo
            User       = $SuccessfulUser
            Status     = 'FAILED'
            HttpCode   = ''
            Details    = $FailureMessage.Replace("`r", ' ').Replace("`n", ' ')
            Time       = Get-Date
        }
    }
    finally {
        $Password = $null

        # ----------------------------------------------------
        # Delete Redfish session
        # This can fail if iLO has already started restarting.
        # ----------------------------------------------------

        if ($Token -and $SessionLocation) {
            if ($SessionLocation -match '^https?://') {
                $LogoutUrl = $SessionLocation
            }
            else {
                $LogoutUrl = "https://$Ilo$SessionLocation"
            }

            & curl.exe `
                --silent `
                --insecure `
                --connect-timeout 10 `
                --request DELETE `
                --header "X-Auth-Token: $Token" `
                $LogoutUrl |
                Out-Null
        }

        Remove-Item `
            $SessionHeaders, `
            $SessionResponse, `
            $SessionPayload, `
            $UploadResponse `
            -Force `
            -ErrorAction SilentlyContinue

        $Token = $null
    }

    # The upload starts the update, but the script does not wait
    # for the firmware flashing to reach 100%.
    if ($ServerNumber -lt $IloList.Count) {
        Write-Host ''
        Write-Host "Waiting $DelayBetweenServersSeconds seconds before the next iLO..."
        Start-Sleep -Seconds $DelayBetweenServersSeconds
    }
}

# ------------------------------------------------------------
# Save and display results
# ------------------------------------------------------------

$Results |
    Export-Csv `
        -LiteralPath $ResultsPath `
        -NoTypeInformation `
        -Encoding UTF8

Write-Host ''
Write-Host '============================================================'
Write-Host 'Processing completed'
Write-Host "Results file: $ResultsPath"
Write-Host '============================================================'
Write-Host ''

$Results |
    Format-Table IloAddress, IloType, User, Status, HttpCode, Details -AutoSize