param([switch]$InstallerApproved)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
if(-not $InstallerApproved){throw 'Run browser preparation through the MILLITOPTV installer.'}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$principal=New-Object Security.Principal.WindowsPrincipal($identity)
if($identity.IsSystem -or $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){
 throw 'Browser preparation must run as the original non-elevated interactive user. Start the main installer normally and allow its normal Windows elevation prompt.'
}
$base=Join-Path $env:LOCALAPPDATA 'MILLITOPTV\managed-browser'
$logs=Join-Path $env:LOCALAPPDATA 'MILLITOPTV\install-logs'
New-Item -ItemType Directory -Path $base,$logs -Force|Out-Null
$log=Join-Path $logs ('browser-install-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.txt')
Start-Transcript -LiteralPath $log|Out-Null
$lock=$null;$work=$null;$exitCode=1
try{
 $lock=[IO.File]::Open((Join-Path $base 'installer.lock'),[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 $work=Join-Path $base ('install-work-'+[Guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $work -Force|Out-Null
 $helper=Join-Path $PSScriptRoot 'firefox_provision.ps1'
 $manifest=Join-Path $PSScriptRoot 'firefox_extensions.json'
 $required=@((Get-Content -LiteralPath $manifest -Raw -Encoding UTF8|ConvertFrom-Json).extensions)
 if($required.Count -ne 2){throw 'Required browser extension manifest is invalid.'}
 $shell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
 function Invoke-Prepare([int]$Profile,[string]$Purpose,[bool]$Seed){
  $request=Join-Path $work 'request.json'
  $data=@{action='ensure';profileId=$Profile;purpose=$Purpose;manifest=$manifest;consent=$true;installApproved=$true;templateOnly=$Seed}
  [IO.File]::WriteAllText($request,($data|ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding($false)))
  $lines=@(& $shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $helper -RequestPath $request)
  $code=$LASTEXITCODE
  $prepared=$null
  foreach($line in $lines){
   Write-Host $line
   try{$event=$line|ConvertFrom-Json;if($event.type -eq 'prepared'){$prepared=$event}}catch{}
  }
  if($code -ne 0 -or -not $prepared -or $prepared.extensionsReady -ne $true){throw ('Browser preparation failed for '+$Purpose+' profile '+$Profile+'. See '+$log)}
  return $prepared
 }
 $purposes=[ordered]@{}
 foreach($purpose in @('media','payments')){
  $result=Invoke-Prepare 1 $purpose $true
  $root=Join-Path $base $purpose
  $seed=Join-Path $root 'installer-seed'
  $template=Join-Path $root 'installer-template'
  $stage=Join-Path $root ('template-stage-'+[Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $stage -Force|Out-Null
  $files=@()
  if($purpose -eq 'media'){
   New-Item -ItemType Directory -Path (Join-Path $stage 'extensions') -Force|Out-Null
   $names=@('extensions.json')
   foreach($extension in $required){
    if([string]$extension.id -match '[\\/:]'){throw 'Invalid extension file name.'}
    $names+=('extensions\'+$extension.id+'.xpi')
   }
   foreach($name in $names){
    $source=Join-Path $seed $name
    if(-not(Test-Path -LiteralPath $source -PathType Leaf)){throw ('Installer did not produce required extension file: '+$name)}
    Copy-Item -LiteralPath $source -Destination (Join-Path $stage $name)
    $files+=@{name=$name;sha256=(Get-FileHash -LiteralPath (Join-Path $stage $name) -Algorithm SHA256).Hash}
   }
  }
  # Whitelist only extension binaries and addon metadata. Never copy cookies,
  # logins, browsing history, certificates, session data or site storage.
  $old=Join-Path $root ('template-old-'+[Guid]::NewGuid().ToString('N'))
  if(Test-Path -LiteralPath $template){Move-Item -LiteralPath $template -Destination $old}
  Move-Item -LiteralPath $stage -Destination $template
  if(Test-Path -LiteralPath $old){Remove-Item -LiteralPath $old -Recurse -Force}
  $policy=Join-Path $root 'current\distribution\policies.json'
  $purposes[$purpose]=@{version=(Get-Item -LiteralPath $result.executable).VersionInfo.ProductVersion;policyHash=(Get-FileHash -LiteralPath $policy -Algorithm SHA256).Hash;files=@($files)}
 }
 $profiles=New-Object 'System.Collections.Generic.HashSet[int]'
 [void]$profiles.Add(1)
 $profileRoot=Join-Path $env:LOCALAPPDATA 'MILLITOPTV\firefox'
 if(Test-Path -LiteralPath $profileRoot){
  foreach($dir in @(Get-ChildItem -LiteralPath $profileRoot -Directory)){
   if($dir.Name -match '^(?:payments-)?profile-([0-9]+)$'){
    $number=0;if([int]::TryParse($Matches[1],[ref]$number) -and $number -gt 0){[void]$profiles.Add($number)}
   }
  }
 }
 foreach($profile in @($profiles|Sort-Object)){
  foreach($purpose in @('media','payments')){[void](Invoke-Prepare $profile $purpose $false)}
 }
 $receipt=@{protocol=2;userSid=$identity.User.Value;preparedUtc=[DateTime]::UtcNow.ToString('o');purposes=$purposes}
 $target=Join-Path $base 'install-ready-v2.json';$temp=$target+'.tmp'
 [IO.File]::WriteAllText($temp,($receipt|ConvertTo-Json -Depth 10),(New-Object Text.UTF8Encoding($false)))
 Move-Item -LiteralPath $temp -Destination $target -Force
 Write-Host 'BROWSER_INSTALL_PREPARATION_PASSED'
 $exitCode=0
}catch{Write-Host ('BROWSER_INSTALL_PREPARATION_FAILED: '+$_.Exception.Message)}
finally{
 if($lock){$lock.Dispose()}
 if($work -and (Test-Path -LiteralPath $work)){Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue}
 Stop-Transcript|Out-Null
}
exit $exitCode
