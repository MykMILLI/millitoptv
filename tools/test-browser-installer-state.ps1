param([string]$Project='C:\clones\MILLITOPTV')
$ErrorActionPreference='Stop'
$native=Join-Path $Project 'assets\native\firefox_provision.ps1'
$tokens=$null;$errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($native,[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors|Out-String)}
foreach($name in @('Mozilla-Signed','Write-Json','Active-Extensions','Read-InstallerState','Activate-InstallerProfile')){
 $nodes=@($ast.FindAll({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true))
 if($nodes.Count -ne 1){throw ('Missing isolated test function: '+$name)}
 . ([scriptblock]::Create($nodes[0].Extent.Text))
}
# Signature verification is deliberately mocked ONLY inside this fixture process.
# These tests do not establish that any real Firefox download is trusted or ready.
function Mozilla-Signed([string]$Path){return (Test-Path -LiteralPath $Path -PathType Leaf)}
$root=Join-Path ([IO.Path]::GetTempPath()) ('millitop-browser-fixture-'+[Guid]::NewGuid().ToString('N'))
$previous=$env:LOCALAPPDATA
$passed=0
try{
 $env:LOCALAPPDATA=$root
 $base=Join-Path $root 'MILLITOPTV\managed-browser'
 $purposes=@{}
 foreach($purpose in @('media','payments')){
  $browser=Join-Path $base $purpose
  $template=Join-Path $browser 'installer-template'
  $seed=Join-Path $browser 'installer-seed'
  $current=Join-Path $browser 'current'
  New-Item -ItemType Directory -Path $template,(Join-Path $current 'distribution') -Force|Out-Null
  Copy-Item -LiteralPath (Join-Path $PSHOME 'powershell.exe') -Destination (Join-Path $current 'firefox.exe')
  $policy=Join-Path $current 'distribution\policies.json'
  [IO.File]::WriteAllText($policy,'{"policies":{}}')
  $files=@()
  if($purpose -eq 'media'){
   New-Item -ItemType Directory -Path (Join-Path $template 'extensions') -Force|Out-Null
   $xpi=Join-Path $template 'extensions\fixture@example.invalid.xpi'
   [IO.File]::WriteAllText($xpi,'MOCK EXTENSION BYTES')
   $json=@{addons=@(@{id='fixture@example.invalid';active=$true;appDisabled=$false;userDisabled=$false;path=(Join-Path $seed 'extensions\fixture@example.invalid.xpi')})}|ConvertTo-Json -Depth 6
   [IO.File]::WriteAllText((Join-Path $template 'extensions.json'),$json)
   foreach($name in @('extensions.json','extensions\fixture@example.invalid.xpi')){
    $files+=@{name=$name;sha256=(Get-FileHash -LiteralPath (Join-Path $template $name) -Algorithm SHA256).Hash}
   }
  }
  $purposes[$purpose]=@{version=(Get-Item -LiteralPath (Join-Path $current 'firefox.exe')).VersionInfo.ProductVersion;policyHash=(Get-FileHash -LiteralPath $policy -Algorithm SHA256).Hash;files=@($files)}
 }
 $receipt=@{protocol=2;userSid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value;purposes=$purposes}
 Write-Json (Join-Path $base 'install-ready-v2.json') $receipt
 $required=@(@{id='fixture@example.invalid'})
 $target=Join-Path $root 'MILLITOPTV\firefox\profile-42'
 $exe=Join-Path $base 'media\current\firefox.exe'
 Activate-InstallerProfile 'media' $target $exe $required
 if(-not(Active-Extensions $target $required)){throw 'Profile activation fixture failed.'}
 $data=Get-Content -LiteralPath (Join-Path $target 'extensions.json') -Raw|ConvertFrom-Json
 if($data.addons[0].path -cne (Join-Path $target 'extensions\fixture@example.invalid.xpi')){throw 'Extension paths were not relocated.'}
 Write-Host 'PASS: offline fresh-profile materialization and path relocation';$passed++
 $cookie=Join-Path $target 'cookies.sqlite';[IO.File]::WriteAllText($cookie,'PRESERVE')
 $rejected=$false
 try{Activate-InstallerProfile 'media' $target $exe $required}catch{$rejected=$true}
 if(-not $rejected -or [IO.File]::ReadAllText($cookie) -cne 'PRESERVE'){throw 'Existing data was not protected.'}
 Write-Host 'PASS: existing profile data is preserved';$passed++
 $pay=Join-Path $root 'MILLITOPTV\firefox\payments-profile-42'
 Activate-InstallerProfile 'payments' $pay (Join-Path $base 'payments\current\firefox.exe') @()
 if(Test-Path -LiteralPath (Join-Path $pay 'extensions.json')){throw 'Payment profile received media addons.'}
 Write-Host 'PASS: payment profile receives no media extensions';$passed++
 [IO.File]::AppendAllText((Join-Path $base 'media\installer-template\extensions\fixture@example.invalid.xpi'),'TAMPERED')
 $rejected=$false
 try{Activate-InstallerProfile 'media' (Join-Path $root 'MILLITOPTV\firefox\profile-43') $exe $required}catch{$rejected=$true}
 if(-not $rejected){throw 'Tampered template was accepted.'}
 Write-Host 'PASS: altered addon payload is rejected';$passed++
 Write-Host ('ISOLATED_INSTALLER_STATE_TESTS_PASSED: '+$passed)
}finally{
 $env:LOCALAPPDATA=$previous
 if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
