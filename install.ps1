# Ensure the script is run as Administrator
$ErrorActionPreference = "Stop"
function Test-IsAdmin {
    $currentIdentity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($currentIdentity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}
if (-not (Test-IsAdmin)) {
    Write-Host "Restarting script as Administrator..."
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

$ServiceName = "TeamsStatusMonitorService"
$DisplayName = "Teams Status Monitor Service"

$NssmZipUrl = "https://nssm.cc/release/nssm-2.24.zip"
$NssmZipPath = Join-Path $PSScriptRoot "nssm.zip"
$NssmExtractPath = Join-Path $PSScriptRoot "nssm-2.24"
$NssmPath = Join-Path $PSScriptRoot "nssm.exe"

if (-not (Test-Path $NssmPath)) {
    Write-Host "nssm.exe not found. Downloading from $NssmZipUrl..."
    try {
        Invoke-WebRequest -Uri $NssmZipUrl -OutFile $NssmZipPath
        Expand-Archive -Path $NssmZipPath -DestinationPath $PSScriptRoot -Force
        Move-Item -Path "$NssmExtractPath\win64\nssm.exe" -Destination $PSScriptRoot -Force
        Remove-Item -Path $NssmZipPath -Force
        Remove-Item -Path $NssmExtractPath -Recurse -Force
        Write-Host "NSSM installation complete."
    } catch {
        Write-Error "Failed to download or extract NSSM: $_"
        exit 1
    }
}

$ScriptPath = Join-Path $PSScriptRoot "teams-status-monitor.ps1"
$PowerShellExe = (Get-Command powershell.exe).Source

Write-Host "Installing/updating service '$ServiceName' using NSSM..."

# Check if the service exists using the Service Control Manager directly (no nssm argv involved)
$serviceExists = [bool](Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)

if ($serviceExists) {
    Write-Host "Service '$ServiceName' exists. It will be updated." -ForegroundColor Green
    if ((Get-Service -Name $ServiceName).Status -eq 'Running') {
        Stop-Service -Name $ServiceName
    }
    & $NssmPath set $ServiceName Application $PowerShellExe
} else {
    Write-Host "Creating new service '$ServiceName'..."
    # PowerShellExe has no spaces, safe to pass via argv.
    # Install with a placeholder AppParameters; we overwrite it via registry below.
    & $NssmPath install $ServiceName $PowerShellExe "-NoProfile"
}

# --- Write AppParameters, AppDirectory, DisplayName, Start type directly to the registry ---
# This avoids NSSM's/PowerShell's argv quoting entirely for values containing spaces.
$RegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName"
$ParamsRegPath = "$RegPath\Parameters"

if (-not (Test-Path $ParamsRegPath)) {
    New-Item -Path $ParamsRegPath -Force | Out-Null
}

$AppParameters = '-NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'

Set-ItemProperty -Path $ParamsRegPath -Name "AppParameters" -Value $AppParameters
Set-ItemProperty -Path $ParamsRegPath -Name "AppDirectory" -Value $PSScriptRoot
Set-ItemProperty -Path $RegPath -Name "DisplayName" -Value $DisplayName
Set-ItemProperty -Path $RegPath -Name "Start" -Value 2  # SERVICE_AUTO_START

Write-Host "Service '$ServiceName' has been installed/updated."

try {
    Start-Service -Name $ServiceName
    Write-Host "Service '$ServiceName' started successfully." -ForegroundColor Green
} catch {
    Write-Warning "Failed to start service '$ServiceName'. You may need to start it manually."
    Write-Warning $_.Exception.Message
}
