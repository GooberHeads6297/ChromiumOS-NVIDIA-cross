#Requires -Version 5.1
# Load safety/machine.local.conf for host-side install scripts.

function Get-RepoRootFromTools {
    return (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
}

function Normalize-Serial([string]$Value) {
    if ([string]::IsNullOrWhiteSpace($Value)) { return "" }
    return (($Value -replace "[^A-Za-z0-9]", "")).ToUpperInvariant()
}

function Read-MachineConfig {
    $repo = Get-RepoRootFromTools
    $path = Join-Path $repo "safety\machine.local.conf"
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Missing safety\machine.local.conf. Copy safety\machine.local.conf.example and record this machine's disk serials."
    }

    $cfg = @{
        TargetSerial = ""
        TargetUniqueId = ""
        TargetVolumeGuid = ""
        Forbidden = @()
        ProtectedLetters = @()
    }

    foreach ($raw in Get-Content -LiteralPath $path) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith("#")) { continue }
        $eq = $line.IndexOf("=")
        if ($eq -lt 1) { continue }
        $key = $line.Substring(0, $eq).Trim()
        $value = $line.Substring($eq + 1).Trim().Trim('"').Trim("'")
        switch ($key) {
            "INSTALL_TARGET_SERIAL" { $cfg.TargetSerial = Normalize-Serial $value }
            "INSTALL_TARGET_UNIQUE_ID" { $cfg.TargetUniqueId = $value }
            "INSTALL_TARGET_VOLUME_GUID" { $cfg.TargetVolumeGuid = $value }
            "FORBIDDEN_DISK_SERIALS" {
                $cfg.Forbidden = @($value -split "\s+" | Where-Object { $_ } | ForEach-Object { Normalize-Serial $_ })
            }
            "PROTECTED_DRIVE_LETTERS" {
                $cfg.ProtectedLetters = @($value -split "\s+" | Where-Object { $_ } | ForEach-Object { $_.ToUpperInvariant() })
            }
        }
    }

    if (-not $cfg.TargetSerial) {
        throw "safety\machine.local.conf is missing INSTALL_TARGET_SERIAL."
    }
    return $cfg
}
