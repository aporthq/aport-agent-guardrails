#Requires -Version 5.1
$ErrorActionPreference = 'Stop'

$Core = Join-Path $PSScriptRoot 'aport-device-core.mjs'
& node $Core uninstall
exit $LASTEXITCODE
