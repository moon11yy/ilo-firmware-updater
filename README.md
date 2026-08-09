# iLO Firmware Updater

PowerShell-based automation for bulk firmware updates of HPE iLO management controllers.

The project currently provides separate update packages for:

* iLO 4
* iLO 5

Each updater detects the iLO generation, checks the currently installed firmware version, skips unsupported or already updated systems, and records the result of each operation.

> This is an independent community project and is not an official HPE tool.

## Features

* Bulk processing from an iLO address list
* Automatic iLO generation detection
* Separate iLO 4 and iLO 5 update workflows
* Current firmware version detection
* Automatic skip when the target firmware is already installed
* Automatic skip for unsupported iLO generations
* Primary and secondary credential support
* Encrypted Windows credential storage
* No plaintext passwords inside the scripts
* Configurable delay between systems
* Connection timeout handling
* CSV result reporting
* BAT launchers for easier use
* No HPE management application installation required

## Repository Structure

```text
ilo-firmware-updater/
│
├── iLO4/
│   ├── Update-iLO.ps1
│   ├── Create-iLO-Credentials.bat
│   ├── Run-Update-iLO.bat
│   └── ilos.txt.example
│
├── iLO5/
│   ├── Update-iLO.ps1
│   ├── Create-iLO-Credentials.bat
│   ├── Run-Update-iLO.bat
│   └── ilos.txt.example
│
├── .gitignore
├── LICENSE
└── README.md
```

Firmware binaries are intentionally not included in this repository.

## Requirements

* Windows PowerShell 5.1 or newer
* `curl.exe`
* HTTPS connectivity to the target iLO interfaces
* An iLO account with firmware update permissions
* The appropriate firmware BIN file for the target iLO generation

## Downloads

Use the GitHub **Releases** section instead of downloading the complete repository if you only need one updater.

Release packages are provided separately:

```text
iLO4-Firmware-Updater-vX.X.X.zip
iLO5-Firmware-Updater-vX.X.X.zip
```

Do not mix files between the iLO 4 and iLO 5 packages.

## Firmware Files

Firmware files are not distributed with this project.

Obtain the correct firmware for your server and iLO generation through the appropriate authorized source.

Place the firmware BIN file inside the corresponding updater directory.

Example for iLO 5:

```text
iLO5/
├── Update-iLO.ps1
├── Create-iLO-Credentials.bat
├── Run-Update-iLO.bat
├── ilos.txt
└── ilo5_321.bin
```

The firmware filename and target version configured inside `Update-iLO.ps1` must match the firmware being used.

Example:

```powershell
$FirmwarePath = Join-Path $BasePath 'ilo5_321.bin'
$TargetFirmwareVersion = '3.21'
```

## Creating Credentials

Credentials are not stored inside the repository or PowerShell script.

Run:

```text
Create-iLO-Credentials.bat
```

The script asks for:

1. Primary iLO credentials
2. Secondary iLO credentials

The credentials are stored under:

```text
%LOCALAPPDATA%\HPE-iLO-Update
```

Example:

```text
C:\Users\username\AppData\Local\HPE-iLO-Update\
├── ilo-primary-credential.xml
└── ilo-secondary-credential.xml
```

The encrypted credential files are tied to the Windows user and computer that created them.

Do not copy credential XML files between users or computers.

## Target List

Copy:

```text
ilos.txt.example
```

to:

```text
ilos.txt
```

Add one iLO address per line:

```text
192.0.2.10
192.0.2.11
192.0.2.12
```

DNS names can also be used:

```text
server01-ilo.example.local
server02-ilo.example.local
```

Comments can be added using `#`:

```text
# Test systems
192.0.2.10

# Production systems
192.0.2.11
192.0.2.12
```

Blank lines and comments are ignored.

## Running an Update

Run:

```text
Run-Update-iLO.bat
```

The launcher validates that the required files exist and starts `Update-iLO.ps1`.

The updater then:

1. Reads the target list.
2. Connects to each iLO.
3. Tries the primary credential.
4. Tries the secondary credential if authentication is rejected.
5. Detects the iLO generation.
6. Reads the installed firmware version.
7. Skips incompatible iLO generations.
8. Skips systems already running the target version.
9. Starts the firmware update when required.
10. Records the result.

## Example Output

```text
[1/4] Processing iLO: 192.0.2.10

Login successful.
Detected: iLO 5
Current firmware: 2.42
Firmware update required: 2.42 -> 3.21
Firmware upload accepted.
Firmware flashing has started.
```

Already updated:

```text
Detected: iLO 5
Current firmware: 3.21
SKIPPED: Firmware 3.21 is already installed.
```

Wrong generation:

```text
Detected: iLO 4
SKIPPED: Firmware file is for iLO 5.
```

## Credential Fallback

The updater first attempts authentication using:

```text
ilo-primary-credential.xml
```

If the iLO explicitly returns an authentication failure, it waits briefly and tries:

```text
ilo-secondary-credential.xml
```

If both credentials are rejected, the system is marked as failed and processing continues with the next target.

## Delay Between Systems

The delay is configured inside the PowerShell script:

```powershell
$DelayBetweenServersSeconds = 15
```

This controls how long the script waits before starting an update on the next iLO.

It does not change the firmware flashing speed.

A larger value reduces the number of simultaneous firmware updates.

## Firmware Update Behavior

Updating iLO firmware updates the management controller.

The server operating system is expected to continue running.

During the update:

* iLO management access can become unavailable.
* Redfish connectivity can temporarily disappear.
* Remote Console can disconnect.
* The iLO controller restarts after the firmware update.

Do not interrupt power or reset iLO while firmware is being flashed.

## Results

Each run creates a CSV report:

```text
ilo-update-results-YYYYMMDD-HHMMSS.csv
```

Possible statuses include:

```text
UPDATE STARTED
SKIPPED
FAILED
```

### UPDATE STARTED

The firmware update request was accepted.

The firmware may still be flashing after the script continues to the next system.

### SKIPPED

The target was intentionally ignored.

Examples:

* Wrong iLO generation
* Unsupported generation
* Firmware already up to date
* Generation could not be safely identified

### FAILED

The operation failed.

Examples:

* Authentication failure
* Network connectivity failure
* Redfish/API failure
* Missing firmware
* Firmware upload failure
* Insufficient permissions

## Recommended Deployment Process

Before performing a bulk update:

1. Test one non-critical system.
2. Verify that the iLO generation is detected correctly.
3. Verify that the expected current firmware version is reported.
4. Perform the update.
5. Wait for the firmware flash to reach 100%.
6. Verify that iLO returns after restarting.
7. Confirm the new firmware version.
8. Test a small group of systems.
9. Review the CSV report.
10. Continue with larger groups only after successful validation.

## Security

Never commit any of the following:

```text
ilo-primary-credential.xml
ilo-secondary-credential.xml
ilos.txt
*.bin
ilo-update-results-*.csv
```

Do not place usernames, passwords, authentication tokens, internal hostnames, or internal IP addresses directly inside the source code.

Each user should create their own encrypted credential files.

## Recommended .gitignore

```gitignore
# Credentials
*-credential.xml
*.clixml

# Real target lists
ilos.txt

# Firmware
*.bin
Firmware/

# Results
ilo-update-results-*.csv
*.log

# Temporary files
*.tmp
*.temp

# PowerShell user data
*.ps1.user
```

## Disclaimer

Firmware updates are administrative operations that can affect remote management availability.

Always validate firmware compatibility and test the updater on a limited number of systems before performing a large deployment.

Use this project only on systems you are authorized to manage.

## License

Licensed under the MIT License.

See `LICENSE` for details.
