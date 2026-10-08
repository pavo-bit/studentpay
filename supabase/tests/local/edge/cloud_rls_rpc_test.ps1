<#
.SYNOPSIS
  Real-JWT RLS + RPC verification against the DEPLOYED student_pay project.
.DESCRIPTION
  Creates two test users via the Auth admin API, signs them in for real JWTs,
  and drives the RLS matrix + RPC checks through PostgREST (the exact path
  Flutter uses). Cleans up both users afterwards (cascades remove test rows).
  Keys arrive via environment only and are NEVER printed, logged, or stored.
  Test data is prefixed smoke-rls- and never touches other rows.
.EXAMPLE
  $env:SMOKE_ANON_KEY='...'; $env:SMOKE_SERVICE_KEY='...'
  .\cloud_rls_rpc_test.ps1 -ProjectRef gydamrbanegvkgztqovf
#>
param([Parameter(Mandatory = $true)][string]$ProjectRef)
$ErrorActionPreference = 'Stop'
$anon = $env:SMOKE_ANON_KEY
$svc = $env:SMOKE_SERVICE_KEY
if ([string]::IsNullOrWhiteSpace($anon) -or [string]::IsNullOrWhiteSpace($svc)) {
  throw 'Set SMOKE_ANON_KEY and SMOKE_SERVICE_KEY first (env only).'
}
$base = "https://$ProjectRef.supabase.co"
$H = { param($token) @{ apikey = $anon; Authorization = "Bearer $token"; 'Content-Type' = 'application/json' } }
$script:fail = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
  $flag = if ($ok) { 'PASS' } else { 'FAIL' }
  if (-not $ok) { $script:fail++ }
  Write-Output ("{0,-6} {1,-52} {2}" -f $flag, $name, $detail)
}
function Rest([string]$method, [string]$url, $token, $body = $null, [int[]]$want = @(200, 201, 204)) {
  try {
    $p = @{ Uri = $url; Method = $method; Headers = (& $H $token); TimeoutSec = 40 }
    if ($null -ne $body) { $p.Body = ($body | ConvertTo-Json -Depth 6 -Compress) }
    $r = Invoke-WebRequest @p -UseBasicParsing
    return @{ status = [int]$r.StatusCode; content = $r.Content }
  } catch [System.Net.WebException] {
    $resp = $_.Exception.Response
    $s = if ($resp) { [int]$resp.StatusCode } else { -1 }
    return @{ status = $s; content = '' }
  }
}

$tag = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString()
$ea = "smoke-rls-a-$tag@test.local"; $eb = "smoke-rls-b-$tag@test.local"; $pw = "SmokeTest123!x"
$cm = 'email'  # placeholder to keep shape; real creation below via admin API

# --- create + confirm two users (admin API, service_role, in-memory only) ---
function New-TestUser([string]$email) {
  $r = Rest 'POST' "$base/auth/v1/admin/users" $svc @{
    email = $email; password = $pw; email_confirm = $true
    user_metadata = @{ smoke_test = $true }
  } @(200, 201)
  if ($r.status -notin @(200, 201)) { throw "admin create failed: $($r.status)" }
  return ($r.content | ConvertFrom-Json).id
}
$uidA = New-TestUser $ea
$uidB = New-TestUser $eb
Check 'setup: two confirmed test users created' ($uidA -and $uidB)

function SignIn([string]$email) {
  $r = Rest 'POST' "$base/auth/v1/token?grant_type=password" $anon @{
    email = $email; password = $pw
  } @(200)
  if ($r.status -ne 200) { throw "sign-in failed: $($r.status)" }
  return ($r.content | ConvertFrom-Json).access_token
}
$jwtA = SignIn $ea
$jwtB = SignIn $eb
Check 'setup: real JWT sessions for A and B' ($jwtA.Length -gt 100 -and $jwtB.Length -gt 100)

try {
  # --- seed: each user owns one profile + goal (via own JWT) ---
  $r = Rest 'POST' "$base/rest/v1/profiles" $jwtA @{ user_id = $uidA; full_name = 'Smoke A' } @(201)
  Check 'A inserts own profile' ($r.status -eq 201) "status=$($r.status)"
  $r = Rest 'POST' "$base/rest/v1/savings_goals" $jwtB @{ user_id = $uidB; name = 'B Goal'; target_amount = 5000 } @(201)
  Check 'B inserts own goal' ($r.status -eq 201) "status=$($r.status)"
  $goalB = if ($r.status -eq 201) { ($r.content | ConvertFrom-Json)[0].id } else { '' }

  # --- RLS matrix through PostgREST ---
  $r = Rest 'GET' "$base/rest/v1/profiles?select=user_id" $jwtA
  $own = ($r.content | ConvertFrom-Json).Count
  Check 'A reads own profile' ($r.status -eq 200 -and $own -ge 1) "rows=$own"
  $r = Rest 'GET' "$base/rest/v1/profiles?user_id=eq.$uidB&select=user_id" $jwtA
  $cross = @($r.content | ConvertFrom-Json).Count
  Check 'A cannot read B profile' ($cross -eq 0) "rows=$cross"
  $r = Rest 'GET' "$base/rest/v1/profiles?user_id=eq.$uidA&select=user_id" $jwtB
  Check 'B cannot read A profile' (@($r.content | ConvertFrom-Json).Count -eq 0)
  $r = Rest 'PATCH' "$base/rest/v1/savings_goals?id=eq.$goalB" $jwtA @{ name = 'hacked' } @(200, 204)
  $patched = if ($r.content) { @(($r.content | ConvertFrom-Json)).Count } else { 0 }
  Check 'A cannot update B goal' ($patched -eq 0) "rows=$patched"
  $r = Rest 'GET' "$base/rest/v1/transactions?select=id" $null @(401)
  Check 'unauthenticated REST is rejected' ($r.status -eq 401) "status=$($r.status)"

  # --- RPC: payment idempotency + validation (real JWT, real DB) ---
  $payBody = @{ p_merchant = 'Smoke Canteen'; p_amount = 50; p_reference = "SMOKE-$tag"; p_category = 'Food' }
  $r1 = Rest 'POST' "$base/rest/v1/rpc/create_payment" $jwtA $payBody @(200)
  $r2 = Rest 'POST' "$base/rest/v1/rpc/create_payment" $jwtA $payBody @(200)
  $id1 = ($r1.content | ConvertFrom-Json).id; $id2 = ($r2.content | ConvertFrom-Json).id
  Check 'create_payment idempotent replay' ($r1.status -eq 200 -and $id1 -eq $id2) "same=$($id1 -eq $id2)"
  $r = Rest 'POST' "$base/rest/v1/rpc/create_payment" $jwtA @{ p_merchant = 'X'; p_amount = -5; p_reference = "SMOKE-BAD-$tag" } @(400)
  Check 'negative amount rejected' ($r.status -ge 400) "status=$($r.status)"

  # --- RPC: goal contribution + request/mark-paid (live 021 D1 proof) ---
  $r = Rest 'POST' "$base/rest/v1/savings_goals" $jwtA @{ user_id = $uidA; name = 'Smoke Goal'; target_amount = 1000 } @(201)
  $goalA = ($r.content | ConvertFrom-Json)[0].id
  $r = Rest 'POST' "$base/rest/v1/rpc/add_goal_contribution" $jwtA @{ p_goal_id = $goalA; p_amount = 400; p_note = $null; p_idempotency_key = "GC-$tag" } @(200)
  $cur = ($r.content | ConvertFrom-Json).current_amount
  Check 'goal contribution advances' ($cur -eq 400) "current=$cur"
  $r = Rest 'POST' "$base/rest/v1/rpc/add_goal_contribution" $jwtA @{ p_goal_id = $goalB; p_amount = 100; p_note = $null; p_idempotency_key = "GC-X-$tag" } @(400)
  Check 'cross-user contribution denied' ($r.status -ge 400) "status=$($r.status)"
  $r = Rest 'POST' "$base/rest/v1/rpc/request_money" $jwtA @{ p_recipient_id = $uidB; p_amount = 250; p_note = 'lunch'; p_idempotency_key = "REQ-$tag" } @(200)
  $reqId = ($r.content | ConvertFrom-Json).id
  Check 'request_money creates pending' ($r.status -eq 200 -and $reqId) "status=$($r.status)"
  $r = Rest 'POST' "$base/rest/v1/rpc/mark_request_paid" $jwtA @{ p_request_id = $reqId } @(400)
  Check 'requester cannot mark paid' ($r.status -ge 400) "status=$($r.status)"
  $r = Rest 'POST' "$base/rest/v1/rpc/mark_request_paid" $jwtB @{ p_request_id = $reqId } @(200)
  $st = ($r.content | ConvertFrom-Json).status
  Check '021-D1 recipient marks paid (was impossible pre-021)' ($st -eq 'paid') "status=$st"
  $r = Rest 'POST' "$base/rest/v1/rpc/reconcile_provider_ledger" $jwtA @{} @(200)
  Check '021-D2 reconcile runs without enum error' ($r.status -eq 200) "status=$($r.status)"
} finally {
  # --- cleanup: delete test users (cascades test rows); keys cleared ---
  foreach ($u in @($uidA, $uidB)) {
    if ($u) { [void](Rest 'DELETE' "$base/auth/v1/admin/users/$u" $svc @(200, 204, 404)) }
  }
  $anon = $null; $svc = $null; $jwtA = $null; $jwtB = $null
  Remove-Item Env:\SMOKE_ANON_KEY -ErrorAction SilentlyContinue
  Remove-Item Env:\SMOKE_SERVICE_KEY -ErrorAction SilentlyContinue
  Write-Output 'cleanup: test users deleted, keys purged from environment'
}

if ($script:fail -gt 0) { throw "$($script:fail) cloud check(s) FAILED" }
Write-Output 'CLOUD RLS+RPC MATRIX: ALL PASS (real JWTs, PostgREST path)'
