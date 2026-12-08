param(
 [string]$Version='',
 [switch]$SkipWeb,
 [switch]$NewRelease
)
# One command for a full MILLITOP TV release:
#   1. Android APK + GPLv3 source (tools/release-android.ps1), published and hash-verified
#   2. Windows installer for the same version/build (tools/release.ps1 = release.cmd),
#      signed, published, hash-verified and registered PAUSED in the admin dashboard
#   3. Android APK + source registered beside it (paused), after Windows so both share a build
#   4. Web app build + deploy (rebuilds the dashboard, so the new Quick downloads card goes live)
#   5. Confirms the deployed dashboard lists the APK and source ZIP
# Stops at the first failure. Nothing assigns devices or enables rollout.
#   .\ship.cmd                 (or: .\ship.cmd -Version 2.2.0)
#   .\ship.cmd -NewRelease     after an unfinished run when the source has changed since: reserves a
#                              fresh build (Windows first), then builds Android with the same number
$ErrorActionPreference='Stop'
$project=[IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent))
Set-Location -LiteralPath $project
$started=Get-Date

function Step([string]$Name,[scriptblock]$Body){
 Write-Host ''
 Write-Host "=== $Name ===" -ForegroundColor Cyan
 & $Body
 if($LASTEXITCODE -ne 0){throw "$Name failed (exit $LASTEXITCODE). Later steps were not run."}
}
function Invoke-Tool([string]$Script,[string[]]$Arguments){
 & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $Script) @Arguments
}

$dirty=@(git status --porcelain --untracked-files=no)
if($dirty.Count){Write-Host "WARNING: uncommitted changes are included in this release:`n$($dirty -join "`n")" -ForegroundColor Yellow}

try{
 $versionArgs=@(); if($Version){$versionArgs=@('-Version',$Version)}
 if($NewRelease){
  # Windows reserves the new build number; Android is then built with that same number.
  Step 'Windows (new release: installer + dashboard registration)' { Invoke-Tool 'release.ps1' ($versionArgs+@('-NewRelease')) }
  $windows=Get-Content (Join-Path $project '.release\latest-release.json') -Raw|ConvertFrom-Json
  Step 'Android (APK + source, same build)' { Invoke-Tool 'release-android.ps1' @('-Version',[string]$windows.version,'-Build',[string]$windows.build) }
  $android=Get-Content (Join-Path $project '.release\android\latest-android.json') -Raw|ConvertFrom-Json
 }else{
  Step 'Android (APK + source)' { Invoke-Tool 'release-android.ps1' $versionArgs }
  $android=Get-Content (Join-Path $project '.release\android\latest-android.json') -Raw|ConvertFrom-Json

  Step 'Windows (installer + dashboard registration)' { Invoke-Tool 'release.ps1' $versionArgs }
  $windows=Get-Content (Join-Path $project '.release\latest-release.json') -Raw|ConvertFrom-Json
 }
 if([string]$windows.version -cne [string]$android.version -or [int]$windows.build -ne [int]$android.build){
  throw "Paired release mismatch: Android $($android.version)+$($android.build), Windows $($windows.version)+$($windows.build). Rerun after reviewing; nothing else was deployed."
 }
 # After Windows, never before: Windows numbers its build after the highest registered
 # one, so an Android row registered first pushed Windows to the next number.
 Step 'Android release registry (Latest Android APK)' {
  Invoke-Tool 'release-android.ps1' @('-RegisterOnly','-Version',[string]$android.version,'-Build',[string]$android.build)
 }

 if(-not $SkipWeb){
  # The Windows pipeline already ran analyze and the full test suite on this tree.
  Step 'Web app + dashboard rebuild' { Invoke-Tool 'web-deploy\build-and-deploy-web.ps1' @('-SkipTests') }
  Step 'Dashboard Quick downloads check' { Invoke-Tool 'release-android.ps1' @('-VerifyDashboard') }
 }

 $minutes=[int]((Get-Date)-$started).TotalMinutes
 Write-Host ''
 Write-Host "SHIPPED $($windows.version)+$($windows.build) in $minutes min" -ForegroundColor Green
 Write-Host "  Android: $($android.apkUrl)"
 Write-Host "  Windows: $($windows.installerUrl) (registered paused, id $($windows.releaseId))"
 if(-not $SkipWeb){Write-Host '  Web app: https://tvadmin.millitop.net/app/'}
 Write-Host 'Enable the Windows release for your pilot devices in the dashboard when ready.'
}catch{
 Write-Host ''
 Write-Host ("SHIP_STOPPED: "+$_.Exception.Message) -ForegroundColor Red
 Write-Host 'Each step is resumable: rerun .\ship.cmd and finished steps are reused (published files are immutable).'
 exit 1
}
