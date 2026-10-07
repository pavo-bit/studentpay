<#
.SYNOPSIS
  Synthetic W0-W8 webhook smoke test against a DEPLOYED payments-webhook.

.DESCRIPTION
  Drives the exact scenarios proven locally in
  supabase/tests/local/edge/webhook_http_test.ts, but over the network
  against the real Supabase Edge Function URL.

  IMPORTANT: every payload here is SYNTHETIC. This proves the deployed
  function's signature/freshness/parse/idempotency behaviour. It does NOT
  prove agreement with a real payment provider's signing scheme — that
  requires the provider to deliver a webhook and is reported separately.

  The HMAC secret is read from the environment (PROVIDER_WEBHOOK_SECRET) and
  is never written to disk or echoed.

.EXAMPLE
  $env:PROVIDER_WEBHOOK_SECRET = '<secret>'
  .\cloud_webhook_smoke.ps1 -Url https://<ref>.supabase.co/functions/v1/payments-webhook
#>
param(
  [Parameter(Mandatory = $true)][string]$Url,
  [string]$Provider = 'synthetic_smoke',
  [int]$TimeoutSec = 30
)

$ErrorActionPreference = 'Stop'
$secret = $env:PROVIDER_WEBHOOK_SECRET
if ([string]::IsNullOrWhiteSpace($secret)) {
  throw 'PROVIDER_WEBHOOK_SECRET is not set. It must come from the Supabase secret store, never from this repository.'
}

function Get-HmacHex([string]$key, [string]$raw) {
  $h = [System.Security.Cryptography.HMACSHA256]::new([System.Text.Encoding]::UTF8.GetBytes($key))
  try {
    return (($h.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($raw)) | ForEach-Object { $_.ToString('x2') }) -join '')
  } finally { $h.Dispose() }
}

$script:rpcReached = 'unknown'   # cannot observe server-side; reported as indirect signal

function Invoke-Case {
  param([string]$Name, [string]$Raw, [string]$Sig, [int]$ExpectStatus, [string]$ExpectDecision = '', [int]$ExpectAgeMinutes)
  $headers = @{ 'content-type' = 'application/json' }
  if ($null -ne $Sig) { $headers['x-signature'] = $Sig }
  try {
    $r = Invoke-WebRequest -Uri $Url -Method POST -Headers $headers -Body $Raw -TimeoutSec $TimeoutSec -UseBasicParsing
    $status = [int]$r.StatusCode
    $body = $r.Content
  } catch [System.Net.WebException] {
    $status = [int]$_.Exception.Response.StatusCode
    $body = ''
  }
  $ok = ($status -eq $ExpectStatus)
  $decision = ''
  if ($body) { try { $decision = ($body | ConvertFrom-Json).decision } catch { $decision = '(non-json)' } }
  if ($ExpectDecision -and $decision -ne $ExpectDecision) { $ok = $false }
  $flag = if ($ok) { 'PASS' } else { 'FAIL' }
  Write-Output ("{0,-6} {1,-34} status={2} (want {3}) decision={4}" -f $flag, $Name, $status, $ExpectStatus, $decision)
  if (-not $ok) { throw "case failed: $Name" }
}

function New-Event {
  param([string]$Id, [string]$Type = 'payment.created', [string]$Status = 'pending', [int]$AgeMinutes = 0, [Nullable[double]]$Amount = 500, [string]$Reference = '')
  $at = (Get-Date).AddMinutes(-$AgeMinutes).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  $resource = @{ at = $at; reference = $(if ($Reference) { $Reference } else { "REF-$Id" }); status = $Status }
  if ($null -ne $Amount) { $resource['amount'] = $Amount; $resource['currency'] = 'INR' }
  return @{ provider = $Provider; event_id = $Id; type = $Type; resource = $resource } | ConvertTo-Json -Depth 5 -Compress
}

$stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
Write-Output "synthetic smoke against $Url (synthetic payloads, not provider-originated)"

# W8 method gate
try {
  Invoke-WebRequest -Uri $Url -Method GET -TimeoutSec $TimeoutSec -UseBasicParsing | Out-Null
  Write-Output 'FAIL   W8  GET not rejected'; throw 'W8 failed'
} catch [System.Net.WebException] {
  $s = [int]$_.Exception.Response.StatusCode
  if ($s -eq 405) { Write-Output 'PASS   W8  GET rejected with 405' }
  else { Write-Output "FAIL   W8  GET returned $s"; throw 'W8 failed' }
}

$missing = New-Event "w1-missing-$stamp" -Amount $null
Invoke-Case 'W1a missing signature -> 401' $missing $null 401

$good = New-Event "w1-bad-$stamp" -Amount $null
Invoke-Case 'W1b wrong signature -> 401' $good 'not-a-valid-hmac' 401

# W1c: valid HMAC over a *different* body than the one sent (replay of the
# signature against mutated content) must still be rejected.
$signatureForOther = Get-HmacHex $secret (New-Event "w1-other-$stamp" -Amount $null)
Invoke-Case 'W1c signature of other body -> 401' $good $signatureForOther 401

$malformed = '{not json'
Invoke-Case 'W4  malformed payload -> 400' $malformed (Get-HmacHex $secret $malformed) 400

$stale = New-Event "w3-stale-$stamp" -AgeMinutes 20 -Amount $null
Invoke-Case 'W3  stale event -> 200 ignored' $stale (Get-HmacHex $secret $stale) 200 'ignored'

$future = New-Event "w3-future-$stamp" -AgeMinutes -30 -Amount $null
Invoke-Case 'W3b future event -> 200 ignored' $future (Get-HmacHex $secret $future) 200 'ignored'

$valid = New-Event "w0-$stamp"
Invoke-Case 'W0  valid event -> 200 applied' $valid (Get-HmacHex $secret $valid) 200 'applied'

$replay = New-Event "w0-$stamp"
Invoke-Case 'W2/W7 redelivery -> 200 applied' $replay (Get-HmacHex $secret $replay) 200 'applied'

$unknown = New-Event "w5-$stamp" -Type 'payment.mystery' -Status 'unknown' -Amount $null -Reference "REF-w5-$stamp"
Invoke-Case 'W5  unknown type -> 200 applied' $unknown (Get-HmacHex $secret $unknown) 200 'applied'

# W6 out-of-order: terminal then its own predecessor, same reference.
$ref = "REF-ooo-$stamp"
$terminal = New-Event "w6-late-$stamp" -Type 'payment.succeeded' -Status 'succeeded' -Amount 100 -Reference $ref
Invoke-Case 'W6a terminal first -> 200 applied' $terminal (Get-HmacHex $secret $terminal) 200 'applied'
$earlier = New-Event "w6-early-$stamp" -Amount $null -Reference $ref
Invoke-Case 'W6b earlier delivery -> 200 applied' $earlier (Get-HmacHex $secret $earlier) 200 'applied'

Write-Output ''
Write-Output 'server-side effects are NOT visible from here. Confirm with a privileged read:'
Write-Output "  select event_id, status, count(*) over (partition by event_id)"
Write-Output "  from provider_events where provider = '$Provider' and event_id like '%$stamp%';"
Write-Output '  exactly one row per event_id is expected (W2/W7 dedupe), and W3/W3b must have no rows at all.'