param(
 [string]$Version='',
 [int]$Build=0,
 [switch]$SkipBuild,
 [switch]$VerifyDashboard,
 [switch]$RegisterOnly
)
# Android half of the paired release (see tools/README-release.md):
#   1. reserves the same version/build the Windows pipeline (release.cmd) will use next,
#   2. builds the universal APK with the existing development key and checks the signer
#      matches the pinned certificate (androidSignerSha256 in release.config.json),
#   3. packages the GPLv3 corresponding source ZIP,
#   4. publishes both immutably to the host's /downloads and verifies the public SHA-256,
#   5. adds both to the dashboard's Quick downloads list (web/standalone-downloads.json).
# The Quick downloads card goes live when the dashboard is rebuilt (the web deploy does
# that); then run with -VerifyDashboard to confirm the deployed dashboard shows the APK.
# Never assigns devices, enables rollout or touches the Windows signing key.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'release-core.ps1')
$project=[IO.Path]::GetFullPath((Split-Path $PSScriptRoot -Parent)).TrimEnd('\')
Set-Location -LiteralPath $project
$config=Read-ReleaseJson (Join-Path $PSScriptRoot 'release.config.json')
$origin=Get-ReleaseOrigin $config.publicOrigin
$alias=[string]$config.serverAlias
if($alias -notmatch '^[a-zA-Z0-9._-]+$'){throw 'Invalid SSH alias.'}
$out=Join-Path $project '.release\android'
New-Item -ItemType Directory -Force -Path $out|Out-Null
$receiptPath=Join-Path $out 'latest-android.json'

function Invoke-Remote([string]$Script){
 # Windows PowerShell 5.1 mangles multi-line stdin to native commands, so ship a file.
 $local=Join-Path $env:TEMP ('mtv-remote-'+[guid]::NewGuid().ToString('N')+'.sh')
 $remote='/tmp/'+(Split-Path $local -Leaf)
 [IO.File]::WriteAllText($local,($Script -replace "`r",''),(New-Object Text.UTF8Encoding($false)))
 try{
  & scp -oBatchMode=yes -oStrictHostKeyChecking=yes $local "${alias}:$remote"
  if($LASTEXITCODE -ne 0){throw 'scp of remote step failed.'}
  & ssh -oBatchMode=yes -oStrictHostKeyChecking=yes -oConnectTimeout=20 $alias "bash $remote; c=`$?; rm -f $remote; exit `$c"
  if($LASTEXITCODE -ne 0){throw "Remote step failed (exit $LASTEXITCODE)."}
 }finally{Remove-Item $local -ErrorAction SilentlyContinue}
}
function Assert-PublicFile([string]$Url,[string]$Sha256,[long]$Size){
 $tmp=Join-Path $env:TEMP ('mtv-verify-'+[guid]::NewGuid().ToString('N'))
 try{
  Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 900
  $got=(Get-FileHash $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
  if($got -cne $Sha256 -or (Get-Item $tmp).Length -ne $Size){throw "Public download does not match: $Url"}
  Write-Host "VERIFIED $Url ($Size bytes, sha256 $Sha256)" -ForegroundColor Green
 }finally{Remove-Item $tmp -ErrorAction SilentlyContinue}
}

function Connect-Dashboard(){
 $credential=Import-Clixml -LiteralPath (Get-ReleaseCredentialPath $origin)
 try{return Connect-ReleaseDashboard $origin $credential}finally{$credential=$null}
}

# Registers the APK and source ZIP in the dashboard's release registry (the
# Releases panel's "Latest Android APK" card and Android deployments read it).
# Rows are created paused and never assigned; existing rows must match exactly.
function Register-AndroidBuild([string]$Version,[int]$Build){
 $tag=($Version -replace '\.','-')+"-build-$Build"
 $list=(Get-Content (Join-Path $project 'tmp_remote_dashboard\web\standalone-downloads.json') -Raw -Encoding UTF8|ConvertFrom-Json).downloads
 $apk=$list|Where-Object{$_.id -eq "android-development-$tag"}|Select-Object -First 1
 $src=$list|Where-Object{$_.id -eq "source-release-$tag"}|Select-Object -First 1
 if(-not $apk -or -not $src){throw "$Version+$Build is not in Quick downloads yet; publish it before registering."}
 $session=Connect-Dashboard
 $rows=@(Get-RegisteredReleases $origin $session.Token)
 $windows=$rows|Where-Object{$_.version -ceq $Version -and [int]$_.build -eq $Build -and $_.platform -eq 'windows-x64'}|Select-Object -First 1
 # Same notes as the paired Windows build; before Windows registers, the notes it will use.
 $notes=if($windows){[string]$windows.notes}else{[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'release-notes.md')).Replace("`r`n","`n").Trim()}
 foreach($item in @(@{platform='android-universal';entry=$apk},@{platform='source';entry=$src})){
  $meta=[ordered]@{version=$Version;build=$Build;notes=$notes;installerUrl=$origin+[string]$item.entry.url;
   sha256=[string]$item.entry.sha256;sizeBytes=[long]$item.entry.sizeBytes;platform=$item.platform}
  $same={param($r) $r.version -ceq $Version -and [int]$r.build -eq $Build -and $r.platform -eq $item.platform}
  if(@($rows|Where-Object{& $same $_}).Count -eq 0){
   $null=Invoke-ReleaseApi $origin 'POST' '/api/admin/releases' $session.Token $meta
   $rows=@(Get-RegisteredReleases $origin $session.Token)
  }
  $match=@($rows|Where-Object{& $same $_})
  if($match.Count -ne 1){throw "Could not confirm the $($item.platform) registration for $Version+$Build."}
  Assert-ReleaseMatch $match[0] $meta
  Write-Host "REGISTERED $($item.platform) $Version+$Build (id $($match[0].id), enabled=$($match[0].enabled))" -ForegroundColor Green
 }
 $session=$null
}

if($RegisterOnly){
 if($Build -le 0){throw 'Use -RegisterOnly with -Build (and -Version if not the configured one).'}
 if(-not $Version){$Version=[string]$config.version}
 Register-AndroidBuild $Version $Build
 return
}

if($VerifyDashboard){
 if(-not(Test-Path $receiptPath)){throw 'No Android release receipt yet.'}
 $receipt=Read-ReleaseJson $receiptPath
 $session=Connect-Dashboard
 $registered=@(Get-RegisteredReleases $origin $session.Token|Where-Object{$_.version -ceq [string]$receipt.version -and [int]$_.build -eq [int]$receipt.build -and $_.platform -eq 'android-universal'})
 $session=$null
 if($registered.Count -ne 1){throw "Android $($receipt.version)+$($receipt.build) is not in the dashboard's release registry (Latest Android APK). Run: tools\release-android.ps1 -RegisterOnly -Build $($receipt.build)"}
 $html=(Invoke-WebRequest -Uri "$origin/" -UseBasicParsing -TimeoutSec 60).Content
 $scripts=[regex]::Matches($html,'src="(/assets/[^"]+\.js)"')|ForEach-Object{$_.Groups[1].Value}
 $found=$false
 foreach($src in $scripts){
  $js=(Invoke-WebRequest -Uri ($origin+$src) -UseBasicParsing -TimeoutSec 120).Content
  if($js.Contains([string]$receipt.apkName) -and $js.Contains([string]$receipt.sourceName)){$found=$true;break}
 }
 if(-not $found){throw "Deployed dashboard does not list $($receipt.apkName) in Quick downloads yet. Rebuild the dashboard (web deploy) and retry."}
 $receipt.dashboardVerified=$true
 Save-ReleaseJson $receiptPath $receipt
 Write-Host "DASHBOARD_QUICK_DOWNLOADS_VERIFIED: $($receipt.apkName) and $($receipt.sourceName)" -ForegroundColor Green
 return
}

# 1. Same version/build rule as release.cmd: next after the registry and local journals.
if(-not $Version){$Version=[string]$config.version}
if($Version -notmatch '^\d+\.\d+\.\d+$'){throw 'Expected a version such as 2.1.0.'}
if($Build -le 0){
 $runs=Join-Path $project '.release\runs'
 $activePath=Join-Path $project '.release\active.json'
 $pending=$null
 if(Test-Path $activePath){
  $activeRun=Join-Path $runs ([string](Read-ReleaseJson $activePath).run)
  $activeState=Join-Path $activeRun 'state.json'
  if(Test-Path $activeState){
   $s=Read-ReleaseJson $activeState
   if(-not $s.completed){$pending=$s}
  }
 }
 if($pending){
  # release.cmd will resume this unfinished Windows run, so Android must match it.
  $Build=[int]$pending.build
  if($Version -cne [string]$pending.version){throw "Unfinished Windows run is $($pending.version)+$($pending.build); rerun with -Version $($pending.version) or start it fresh with release.cmd -NewRelease."}
 }else{
  $credential=Import-Clixml -LiteralPath (Get-ReleaseCredentialPath $origin)
  $session=Connect-ReleaseDashboard $origin $credential
  $rows=@(Get-RegisteredReleases $origin $session.Token)
  $credential=$null;$session=$null
  $local=@()
  foreach($dir in Get-ChildItem $runs -Directory -ErrorAction SilentlyContinue){
   $p=Join-Path $dir.FullName 'state.json'
   if(Test-Path $p){$local+=Read-ReleaseJson $p}
  }
  $Build=Get-NextReleaseBuild $rows $local ([int]$config.minimumBuild)
 }
 if(Test-Path $receiptPath){
  $previous=Read-ReleaseJson $receiptPath
  if([int]$previous.build -eq $Build -and [string]$previous.version -ceq $Version){
   Write-Host "ANDROID_ALREADY_PUBLISHED: $Version+$Build ($($previous.apkName)); Windows has not used this build yet, so it is reused." -ForegroundColor Green
   return
  }
 }
}
Write-Host "ANDROID RELEASE: $Version+$Build" -ForegroundColor Cyan

# 2. Build and check the signer.
$sdk=((Get-Content (Join-Path $project 'android\local.properties')|Where-Object{$_ -like 'sdk.dir=*'}) -replace '^sdk.dir=','').Replace('\\','\')
$tools=(Get-ChildItem (Join-Path $sdk 'build-tools') -Directory|Sort-Object {[version]($_.Name -replace '[^0-9.].*$','')}|Select-Object -Last 1).FullName
$apk=Join-Path $project 'build\app\outputs\flutter-apk\app-release.apk'
if(-not $SkipBuild){
 & cmd /c "flutter build apk --release --build-name=$Version --build-number=$Build > `"$out\build-$Build.log`" 2>&1"
 if($LASTEXITCODE -ne 0){Get-Content "$out\build-$Build.log" -Tail 30;throw 'flutter build apk failed.'}
}
$badging=& (Join-Path $tools 'aapt2.exe') dump badging $apk 2>$null|Select-Object -First 1
if($badging -notmatch "versionCode='$Build'" -or $badging -notmatch "versionName='$([regex]::Escape($Version))'"){throw "APK version is not $Version+$Build : $badging"}
$certs=& cmd /c "`"$tools\apksigner.bat`" verify --print-certs `"$apk`" 2>&1"
if($LASTEXITCODE -ne 0){throw "apksigner verify failed: $certs"}
$signer=(($certs|Select-String 'certificate SHA-256 digest: ([0-9a-f]+)').Matches|Select-Object -First 1).Groups[1].Value
if(-not $signer){throw 'Could not read the APK signer.'}
$pinned=[string]$config.androidSignerSha256
if(-not $pinned){throw "No androidSignerSha256 in release.config.json. Signer is $signer; pin it only after confirming it matches the key existing installs use."}
if($signer -cne $pinned){throw "APK signer $signer differs from the pinned key $pinned. Existing installs could not update. Nothing published."}
$sha=(Get-FileHash $apk -Algorithm SHA256).Hash.ToLowerInvariant()
$size=(Get-Item $apk).Length
$apkName="Millitop-TV-$Version-build-$Build-universal-$($sha.Substring(0,12)).apk"
$staged=Join-Path $out $apkName
Copy-Item $apk $staged -Force

# 3. Corresponding source.
$source=& (Join-Path $PSScriptRoot 'package-release-source.ps1') -Version $Version -Build $Build
$sourceName=Split-Path $source.path -Leaf

# 4. Publish immutably and verify the public copies.
foreach($file in @($staged,$source.path)){
 & scp -oBatchMode=yes -oStrictHostKeyChecking=yes $file "${alias}:/tmp/$(Split-Path $file -Leaf).upload"
 if($LASTEXITCODE -ne 0){throw 'scp failed.'}
}
Invoke-Remote @"
set -euo pipefail
cd ~/millitop-tv-dashboard/releases
for f in '$apkName' '$sourceName'; do
  up=/tmp/`$f.upload
  if [ -e "`$f" ]; then
    if cmp -s "`$up" "`$f"; then echo "already published: `$f"; rm -f "`$up"; else echo "REFUSING to overwrite different `$f" >&2; rm -f "`$up"; exit 3; fi
  else
    chmod 644 "`$up"; mv -n "`$up" "`$f"; echo "published: `$f"
  fi
done
"@
Assert-PublicFile "$origin/downloads/$apkName" $sha $size
Assert-PublicFile "$origin/downloads/$sourceName" ([string]$source.sha256) ([long]$source.sizeBytes)

# 5. Quick downloads entries (newest first), dashboard and repo copy kept identical.
$tag=($Version -replace '\.','-')+"-build-$Build"
$entries=@(
 [ordered]@{id="android-development-$tag";platform='android-universal';version="$Version+$Build";title='MILLITOP TV Android universal development build';
  downloadLabel='Download Android APK (Development key-signed)';url="/downloads/$apkName";sha256=$sha;sizeBytes=$size;
  hint='Development-key-signed sideload/testing package. Keep using the same signing key for upgrade compatibility; this is not production/store signing.'},
 [ordered]@{id="source-release-$tag";platform='source';category='source';version="$Version+$Build";title='MILLITOP TV GPLv3 corresponding source';
  downloadLabel='Download corresponding source ZIP';url="/downloads/$sourceName";sha256=[string]$source.sha256;sizeBytes=[long]$source.sizeBytes;
  hint='Full application source/build inputs, GPLv3 license, README build instructions, and SOURCE-MANIFEST hashes.'}
)
$b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($entries|ConvertTo-Json -Depth 4 -Compress)))
Invoke-Remote @"
set -euo pipefail
cd ~/millitop-tv-dashboard/web
cp -p standalone-downloads.json "standalone-downloads.json.bak-`$(date +%Y%m%d%H%M%S)"
python3 - '$b64' <<'PY'
import base64, json, sys
new = json.loads(base64.b64decode(sys.argv[1]).decode('utf-8'))
with open('standalone-downloads.json', encoding='utf-8-sig') as f:
    doc = json.load(f)
ids = {e['id'] for e in new}
doc['downloads'] = new + [e for e in doc['downloads'] if e.get('id') not in ids]
with open('standalone-downloads.json.tmp', 'w', encoding='utf-8') as f:
    json.dump(doc, f, indent=2, ensure_ascii=False)
    f.write('\n')
PY
mv standalone-downloads.json.tmp standalone-downloads.json
echo 'Quick downloads list updated'
"@
& scp -oBatchMode=yes -oStrictHostKeyChecking=yes "${alias}:millitop-tv-dashboard/web/standalone-downloads.json" (Join-Path $project 'tmp_remote_dashboard\web\standalone-downloads.json')
if($LASTEXITCODE -ne 0){throw 'Could not copy the updated Quick downloads list back.'}

# 6. Release registry: the Releases panel's "Latest Android APK" and Android deployments.
# Only once the paired Windows build is registered. release.cmd numbers its build after
# the highest registered one, so registering Android first made Windows skip to the next
# number and broke the pair (Android 76, Windows 77). ship.cmd registers Android right
# after Windows; by hand, run -RegisterOnly -Build <n> after release.cmd.
$session=Connect-Dashboard
$windowsRegistered=@(Get-RegisteredReleases $origin $session.Token|Where-Object{$_.version -ceq $Version -and [int]$_.build -eq $Build -and $_.platform -eq 'windows-x64'}).Count -gt 0
$session=$null
if($windowsRegistered){Register-AndroidBuild $Version $Build}

$receipt=[ordered]@{version=$Version;build=$Build;apkName=$apkName;apkUrl="$origin/downloads/$apkName";apkSha256=$sha;apkBytes=$size;signerSha256=$signer;
 sourceName=$sourceName;sourceUrl="$origin/downloads/$sourceName";sourceSha256=[string]$source.sha256;sourceBytes=[long]$source.sizeBytes;dashboardVerified=$false}
Save-ReleaseJson $receiptPath $receipt
$receipt|ConvertTo-Json
if($windowsRegistered){
 Write-Host "ANDROID_PUBLISHED: $Version+$Build, registered beside Windows $Version+$Build. Next: the web deploy, then this script with -VerifyDashboard." -ForegroundColor Green
}else{
 Write-Host "ANDROID_PUBLISHED: $Version+$Build (not in the release registry yet). Next: release.cmd (Windows, must also be build $Build), then this script with -RegisterOnly -Build $Build, then the web deploy, then this script with -VerifyDashboard." -ForegroundColor Green
}
