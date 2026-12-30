#Requires -Version 5.1
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
python3 (Join-Path $root "tests\validate_repair.py")
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python3 (Join-Path $root "tests\run_repair_e2e.py")
exit $LASTEXITCODE
