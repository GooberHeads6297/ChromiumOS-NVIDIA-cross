#Requires -Version 5.1
# Compatibility wrapper. Use tools\rebuild-and-install.ps1.
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "rebuild-and-install.ps1")
exit $LASTEXITCODE
