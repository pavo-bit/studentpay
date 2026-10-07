param([switch]$SkipDb)
# Continue (not Stop): postgres writes LOG/ERROR lines to stderr, which
# PowerShell 5.1 surfaces as NativeCommandError records; those are the test
# signal we parse, not script failures.
$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) # project root
$pgBin = 'C:\Program Files\PostgreSQL\16\bin'
$pgData = 'E:\pgdata'
$py = 'C:\Python313\python.exe'
$log = Join-Path $PSScriptRoot 'validation.log'
if (Test-Path $log) { Remove-Item $log }
if (-not (Test-Path "$pgBin\postgres.exe")) {
  throw "PostgreSQL 16 not found at $pgBin"
}
$env:PATH = "$pgBin;" + $env:PATH

# Runs one .sql file through the line-oriented postgres single-user backend.
# Invoked in-process (no nested PowerShell) so it still works on a full C:.
function Invoke-SqlFile([string]$file) {
  $out = 'E:\sql_out.txt'
  & $py (Join-Path $PSScriptRoot 'split_sql.py') $file 2>$null |
    & "$pgBin\postgres" --single -D $pgData postgres 2>&1 |
    Out-File -Encoding utf8 $out
  return $out
}

function Report([string]$label, [string]$out, [string]$markerPattern) {
  $errors = @(Select-String -Path $out -Pattern 'ERROR: ')
  $marker = if ($markerPattern) { Select-String -Path $out -Pattern $markerPattern } else { $null }
  $ok = $errors.Count -eq 0 -and ($markerPattern -eq '' -or $marker)
  $status = if ($ok) { 'PASS' } else { 'FAIL' }
  Add-Content $log ("{0,-48} {1}  errors={2}{3}" -f $label, $status, $errors.Count,
    $(if ($markerPattern) { "  marker=$([bool]$marker)" } else { '' }))
  Write-Output ("{0,-48} {1}  errors={2}{3}" -f $label, $status, $errors.Count,
    $(if ($markerPattern) { "  marker=$([bool]$marker)" } else { '' }))
  if (-not $ok) {
    $errors | Select-Object -First 5 | ForEach-Object { Add-Content $log ("    " + $_.Line.Trim()) }
  }
}

function Run-File([string]$file, [string]$markerPattern, [string]$label) {
  $out = Invoke-SqlFile $file
  Report $label $out $markerPattern
}

if (-not $SkipDb) {
  # --- clean cluster, full migration chain (Phase 3 + Phase 11) --------------
  if (Test-Path $pgData) { Remove-Item $pgData -Recurse -Force }
  New-Item -ItemType Directory -Force $pgData | Out-Null
  initdb -D $pgData -U postgres --auth=trust -E UTF8 | Out-Null
  & (Join-Path $PSScriptRoot 'build_db.ps1') | Out-Null
  $buildErrors = @(Select-String -Path (Join-Path $PSScriptRoot 'build.log') -Pattern 'ERROR: ')
  $status = if ($buildErrors.Count -eq 0) { 'PASS' } else { 'FAIL' }
  Add-Content $log ("{0,-48} {1}  errors={2}" -f 'build: shim + migrations 001..021', $status, $buildErrors.Count)
  Write-Output ("{0,-48} {1}  errors={2}" -f 'build: shim + migrations 001..021', $status, $buildErrors.Count)
}

# --- SQL validation suites ---------------------------------------------------
Run-File (Join-Path $PSScriptRoot 'validate_1_schema.sql') 'VALIDATE_1_DONE' 'v1 schema/RLS/index/trigger inventory'
Run-File (Join-Path $PSScriptRoot 'validate_2_security.sql') 'v2_tblock = "done"' 'v2 security: policies + guards + RPC authz'
Run-File (Join-Path $PSScriptRoot 'validate_3_rpc.sql') 'v3_tblock = "done"' 'v3 RPC: idempotency, atomicity, states'
Run-File (Join-Path $PSScriptRoot 'validate_4_webhook.sql') 'v4_tblock = "done"' 'v4 provider pipeline + reconciliation'
Run-File (Join-Path $root 'supabase\tests\hardening_checks.sql') '' 'repo hardening_checks.sql'
Run-File (Join-Path $root 'supabase\tests\reconcile_checks.sql') '' 'repo reconcile_checks.sql'
Run-File (Join-Path $root 'supabase\tests\webhook_checks.sql') '' 'repo webhook_checks.sql'
Run-File (Join-Path $root 'supabase\tests\rls_checks.sql') '' 'repo rls_checks.sql'

# --- Edge Function (Deno): type check + W0..W8 over real HTTP ---------------
if (Test-Path 'E:\denobin\deno.exe') {
  $env:DENO_DIR = 'E:\denocache'
  $env:WEBHOOK_RPC_LOG = 'E:\rpc_calls.jsonl'
  $env:WEBHOOK_TEST_PORT = '8799'
  Remove-Item $env:WEBHOOK_RPC_LOG -ErrorAction SilentlyContinue
  $edgeOut = 'E:\edge_out.txt'
  & 'E:\denobin\deno.exe' check --no-lock "$root\supabase\functions\payments-webhook\index.ts" > $edgeOut 2>&1
  $st = if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
  Add-Content $log ("{0,-48} {1}" -f 'edge: deno check (real std + supabase-js)', $st)
  Write-Output ("{0,-48} {1}" -f 'edge: deno check (real std + supabase-js)', $st)

  & 'E:\denobin\deno.exe' test --no-lock --allow-env --allow-net=127.0.0.1:8799 --allow-read --allow-write=$env:WEBHOOK_RPC_LOG --import-map="$PSScriptRoot\edge\import_map.json" "$PSScriptRoot\edge\webhook_http_test.ts" > $edgeOut 2>&1
  $line = (Select-String -Path $edgeOut -Pattern 'passed \(\d+ steps\)' | Select-Object -Last 1)
  $steps = if ($line) { ($line -replace '\x1b\[[0-9;]*m', '').Trim() } else { 'no result line' }
  $st = if ($LASTEXITCODE -eq 0) { 'PASS' } else { 'FAIL' }
  Add-Content $log ("{0,-48} {1}  {2}" -f 'edge: W0-W8 webhook HTTP suite', $st, $steps)
  Write-Output ("{0,-48} {1}  {2}" -f 'edge: W0-W8 webhook HTTP suite', $st, $steps)
} else {
  Write-Output 'edge: SKIPPED (deno not installed at E:\denobin\deno.exe)'
}
Write-Output "log: $log"