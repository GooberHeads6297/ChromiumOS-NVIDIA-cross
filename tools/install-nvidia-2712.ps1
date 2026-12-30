#Requires -Version 5.1
# Compatibility wrapper. Use tools\install-nvidia.ps1.
[CmdletBinding()]
param(
    [switch]$Chrome
)
$installer = Join-Path $PSScriptRoot "install-nvidia.ps1"
if ($Chrome) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installer -Chrome
} else {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installer
}
exit $LASTEXITCODE
