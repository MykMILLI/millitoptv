param(
    [string]$Project = "C:\clones\MILLITOPTV",
    [string]$VcRedist = "$HOME\Downloads\VC_redist.x64.exe",
    [string]$WebView2Installer = "$HOME\Downloads\MicrosoftEdgeWebView2RuntimeInstallerX64.exe",
    [string]$SqliteDll = "",
    [string]$InnoCompiler = "",
    [string]$Version = "1.0.1",
    [int]$Build = 2,
    [string]$ResultFile = ""
)
$ErrorActionPreference = "Stop"
function Assert-MicrosoftInstaller([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Missing prerequisite installer: $Path. Download it from Microsoft's official site."
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or
        $null -eq $signature.SignerCertificate -or
        $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation(?:,|$)') {
        throw "Microsoft signature verification failed for $Path. Do not use this file."
    }
}
function Assert-X64Dll([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 256 -or $bytes[0] -ne 77 -or $bytes[1] -ne 90) {
        throw "Not a valid Windows DLL: $Path"
    }
    $offset = [BitConverter]::ToInt32($bytes, 60)
    if ($offset -lt 0 -or ($offset + 24) -gt $bytes.Length -or
        [BitConverter]::ToUInt32($bytes, $offset) -ne 17744 -or
        [BitConverter]::ToUInt16($bytes, $offset + 4) -ne 34404 -or
        ([BitConverter]::ToUInt16($bytes, $offset + 22) -band 8192) -eq 0) {
        throw "Expected an x64 PE DLL: $Path"
    }
}
if ($Version -notmatch '^\d+\.\d+\.\d+$' -or $Build -lt 1) { throw 'Invalid version or build.' }
if (-not (Test-Path (Join-Path $Project 'pubspec.yaml'))) { throw 'Flutter project not found.' }
Assert-MicrosoftInstaller $VcRedist
Assert-MicrosoftInstaller $WebView2Installer
if (-not $InnoCompiler) {
    foreach ($candidate in @(
        "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
        "$env:ProgramFiles\Inno Setup 6\ISCC.exe"
    )) {
        if (Test-Path -LiteralPath $candidate) { $InnoCompiler = $candidate; break }
    }
}
if (-not $InnoCompiler -or -not (Test-Path -LiteralPath $InnoCompiler)) {
    throw 'Inno Setup compiler not found. Install Inno Setup 6 or supply -InnoCompiler with its ISCC.exe path.'
}
Set-Location -LiteralPath $Project
flutter analyze
if ($LASTEXITCODE -ne 0) { throw 'Flutter analysis failed. Stop and send the diagnostics.' }
flutter test
if ($LASTEXITCODE -ne 0) { throw 'Flutter tests failed. Stop and send the test output.' }
flutter build windows --release --build-name=$Version --build-number=$Build
if ($LASTEXITCODE -ne 0) { throw 'Flutter release build failed.' }
$release = Join-Path $Project 'build\windows\x64\runner\Release'
if (-not (Test-Path (Join-Path $release 'millitop_tv.exe'))) {
    throw "Expected x64 executable missing: $release\millitop_tv.exe"
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$work = Join-Path 'C:\perplexity-outputs' "browser-installer-$Version-$Build-$stamp"
$bundle = Join-Path $work 'bundle'
$prereq = Join-Path $work 'prerequisites'
$output = Join-Path $work 'output'
New-Item -ItemType Directory -Force -Path $bundle,$prereq,$output | Out-Null
Copy-Item -Path (Join-Path $release '*') -Destination $bundle -Recurse -Force
$browserSetup = Join-Path $bundle 'browser-setup'
New-Item -ItemType Directory -Path $browserSetup -Force | Out-Null
foreach ($name in @('firefox_install_prepare.ps1','firefox_provision.ps1','firefox_extensions.json')) {
    Copy-Item -LiteralPath (Join-Path $Project ('assets\native\' + $name)) -Destination $browserSetup
}
$browserNotice = Join-Path $work 'browser-components-notice.txt'
[IO.File]::WriteAllText($browserNotice,
    "MILLITOPTV installs its own Mozilla-signed Firefox browsers and prepares AdBlocker Ultimate and SponsorBlock for media pages. Payment browsing uses a separate browser without media extensions. Setup needs internet access and may take several minutes. Personal Firefox and your default browser are not changed. Browser data stays under the intended Windows user's LocalAppData. Start this installer normally; do not use Run as administrator. Public redistribution/licensing review remains required.",
    (New-Object Text.UTF8Encoding($true)))

if ($SqliteDll) {
    Assert-X64Dll $SqliteDll
    Copy-Item -LiteralPath $SqliteDll -Destination (Join-Path $bundle 'sqlite3.dll') -Force
}
$sqlite = Join-Path $bundle 'sqlite3.dll'
if (-not (Test-Path -LiteralPath $sqlite)) {
    throw 'SQLite runtime missing from release bundle. No installer compiled. Supply -SqliteDll with a trusted x64 sqlite3.dll; do not download a random DLL.'
}
Assert-X64Dll $sqlite
foreach ($file in @('flutter_windows.dll','data\icudtl.dat','data\app.so')) {
    if (-not (Test-Path (Join-Path $bundle $file))) { throw "Release bundle incomplete: $file" }
}
Copy-Item -LiteralPath $VcRedist -Destination (Join-Path $prereq 'VC_redist.x64.exe')
Copy-Item -LiteralPath $WebView2Installer -Destination (Join-Path $prereq 'MicrosoftEdgeWebView2RuntimeInstallerX64.exe')
$iss = Join-Path $work 'millitop-tv.iss'
$utf8 = New-Object System.Text.UTF8Encoding($true)
$template = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('I2lmbmRlZiBCdW5kbGVEaXIKI2Vycm9yIEJ1bmRsZURpciBpcyByZXF1aXJlZAojZW5kaWYKI2lmbmRlZiBQcmVyZXFEaXIKI2Vycm9yIFByZXJlcURpciBpcyByZXF1aXJlZAojZW5kaWYKI2lmbmRlZiBSZWxlYXNlVmVyc2lvbgojZXJyb3IgUmVsZWFzZVZlcnNpb24gaXMgcmVxdWlyZWQKI2VuZGlmCiNpZm5kZWYgUmVsZWFzZUJ1aWxkCiNlcnJvciBSZWxlYXNlQnVpbGQgaXMgcmVxdWlyZWQKI2VuZGlmCiNpZm5kZWYgT3V0cHV0Rm9sZGVyCiNlcnJvciBPdXRwdXRGb2xkZXIgaXMgcmVxdWlyZWQKI2VuZGlmCltTZXR1cF0KQXBwSWQ9e3s3N0MzNkQzMC1DNjg1LTQ4NTctQkFBNC1FNjc1MDIwQUJGMTh9CkFwcE5hbWU9TWlsbGl0b3AgVFYKQXBwVmVyc2lvbj17I1JlbGVhc2VWZXJzaW9ufQpBcHBWZXJOYW1lPU1pbGxpdG9wIFRWIHsjUmVsZWFzZVZlcnNpb259K3sjUmVsZWFzZUJ1aWxkfQpBcHBQdWJsaXNoZXI9TWlsbGl0b3AKRGVmYXVsdERpck5hbWU9e2F1dG9wZn1cTWlsbGl0b3AgVFYKRGVmYXVsdEdyb3VwTmFtZT1NaWxsaXRvcCBUVgpQcml2aWxlZ2VzUmVxdWlyZWQ9YWRtaW4KQXJjaGl0ZWN0dXJlc0FsbG93ZWQ9eDY0Y29tcGF0aWJsZQpBcmNoaXRlY3R1cmVzSW5zdGFsbEluNjRCaXRNb2RlPXg2NGNvbXBhdGlibGUKTWluVmVyc2lvbj0xMC4wLjE3NzYzCk91dHB1dERpcj17I091dHB1dEZvbGRlcn0KT3V0cHV0QmFzZUZpbGVuYW1lPU1pbGxpdG9wLVRWLXsjUmVsZWFzZVZlcnNpb259LWJ1aWxkLXsjUmVsZWFzZUJ1aWxkfS13aW5kb3dzLXg2NApDb21wcmVzc2lvbj1sem1hMgpTb2xpZENvbXByZXNzaW9uPXllcwpXaXphcmRTdHlsZT1tb2Rlcm4KSW5mb0JlZm9yZUZpbGU9eyNCcm93c2VyTm90aWNlfQpDbG9zZUFwcGxpY2F0aW9ucz15ZXMKUmVzdGFydEFwcGxpY2F0aW9ucz1ubwpVbmluc3RhbGxEaXNwbGF5SWNvbj17YXBwfVxtaWxsaXRvcF90di5leGUKU2V0dXBMb2dnaW5nPXllcwpEaXNhYmxlUHJvZ3JhbUdyb3VwUGFnZT15ZXMKW0ZpbGVzXQpTb3VyY2U6ICJ7I0J1bmRsZURpcn1cKiI7IERlc3REaXI6ICJ7YXBwfSI7IEZsYWdzOiBpZ25vcmV2ZXJzaW9uIHJlY3Vyc2VzdWJkaXJzIGNyZWF0ZWFsbHN1YmRpcnMKU291cmNlOiAieyNQcmVyZXFEaXJ9XFZDX3JlZGlzdC54NjQuZXhlIjsgRmxhZ3M6IGRvbnRjb3B5ClNvdXJjZTogInsjUHJlcmVxRGlyfVxNaWNyb3NvZnRFZGdlV2ViVmlldzJSdW50aW1lSW5zdGFsbGVyWDY0LmV4ZSI7IEZsYWdzOiBkb250Y29weQpbSWNvbnNdCk5hbWU6ICJ7YXV0b3Byb2dyYW1zfVxNaWxsaXRvcCBUViI7IEZpbGVuYW1lOiAie2FwcH1cbWlsbGl0b3BfdHYuZXhlIgpOYW1lOiAie2F1dG9kZXNrdG9wfVxNaWxsaXRvcCBUViI7IEZpbGVuYW1lOiAie2FwcH1cbWlsbGl0b3BfdHYuZXhlIjsgVGFza3M6IGRlc2t0b3BpY29uCltUYXNrc10KTmFtZTogZGVza3RvcGljb247IERlc2NyaXB0aW9uOiAiQ3JlYXRlIGEgZGVza3RvcCBzaG9ydGN1dCI7IEZsYWdzOiB1bmNoZWNrZWQKW1J1bl0KRmlsZW5hbWU6ICJ7YXBwfVxtaWxsaXRvcF90di5leGUiOyBEZXNjcmlwdGlvbjogIk9wZW4gTWlsbGl0b3AgVFYiOyBGbGFnczogbm93YWl0IHBvc3RpbnN0YWxsIHNraXBpZnNpbGVudCBydW5hc29yaWdpbmFsdXNlcgpbQ29kZV0KdmFyCiAgRGVwZW5kZW5jeVBhZ2U6IFRPdXRwdXRNYXJxdWVlUHJvZ3Jlc3NXaXphcmRQYWdlOwogIEJyb3dzZXJQcmVwYXJhdGlvblBhc3NlZDogQm9vbGVhbjsKCmZ1bmN0aW9uIE1hY2hpbmVXZWJWaWV3Mkluc3RhbGxlZDogQm9vbGVhbjsKdmFyCiAgVmVyc2lvbjogU3RyaW5nOwpiZWdpbgogIFJlc3VsdCA6PSBSZWdRdWVyeVN0cmluZ1ZhbHVlKEhLTE0zMiwKICAgICdTT0ZUV0FSRVxNaWNyb3NvZnRcRWRnZVVwZGF0ZVxDbGllbnRzXHtGMzAxNzIyNi1GRTJBLTQyOTUtOEJERi0wMEMzQTlBN0U0QzV9JywKICAgICdwdicsIFZlcnNpb24pOwogIGlmIFJlc3VsdCB0aGVuCiAgICBSZXN1bHQgOj0gKFRyaW0oVmVyc2lvbikgPD4gJycpIGFuZCAoVmVyc2lvbiA8PiAnMC4wLjAuMCcpOwplbmQ7CgpmdW5jdGlvbiBJbnN0YWxsUHJlcmVxdWlzaXRlKGNvbnN0IE5hbWUsIEFyZ3VtZW50cywgU3RhZ2U6IFN0cmluZzsKICBBbGxvd05ld2VyOiBCb29sZWFuKTogU3RyaW5nOwp2YXIKICBDb2RlOiBJbnRlZ2VyOwogIEluc3RhbGxlZDogQ2FyZGluYWw7CmJlZ2luCiAgUmVzdWx0IDo9ICcnOwogIERlcGVuZGVuY3lQYWdlLlNldFRleHQoU3RhZ2UsCiAgICAnV2luZG93cyBpcyBwcmVwYXJpbmcgYSByZXF1aXJlZCBjb21wb25lbnQuIFRoaXMgbWF5IHRha2Ugc2V2ZXJhbCBtaW51dGVzLicpOwogIERlcGVuZGVuY3lQYWdlLlNob3c7CiAgRGVwZW5kZW5jeVBhZ2UuQW5pbWF0ZTsKICB0cnkKICAgIExvZygnUHJlcmVxdWlzaXRlIHN0YXJ0ZWQ6ICcgKyBOYW1lKTsKICAgIEV4dHJhY3RUZW1wb3JhcnlGaWxlKE5hbWUpOwogICAgaWYgbm90IEV4ZWMoRXhwYW5kQ29uc3RhbnQoJ3t0bXB9XCcpICsgTmFtZSwgQXJndW1lbnRzLCAnJywgU1dfSElERSwKICAgICAgZXdXYWl0VW50aWxUZXJtaW5hdGVkLCBDb2RlKSB0aGVuCiAgICBiZWdpbgogICAgICBSZXN1bHQgOj0gJ0NvdWxkIG5vdCBzdGFydCBwcmVyZXF1aXNpdGUgJyArIE5hbWUgKyAnLiBXaW5kb3dzIGVycm9yICcgKyBJbnRUb1N0cihDb2RlKSArICcuJzsKICAgICAgRXhpdDsKICAgIGVuZDsKICAgIExvZygnUHJlcmVxdWlzaXRlIGNvbXBsZXRlZDogJyArIE5hbWUgKyAnOyBleGl0IGNvZGUgJyArIEludFRvU3RyKENvZGUpKTsKICAgIGlmIENvZGUgPSAwIHRoZW4gRXhpdDsKICAgIGlmIChDb2RlID0gMTYzOCkgYW5kIEFsbG93TmV3ZXIgdGhlbgogICAgYmVnaW4KICAgICAgaWYgUmVnUXVlcnlEV29yZFZhbHVlKEhLTE02NCwKICAgICAgICAnU09GVFdBUkVcTWljcm9zb2Z0XFZpc3VhbFN0dWRpb1wxNC4wXFZDXFJ1bnRpbWVzXHg2NCcsCiAgICAgICAgJ0luc3RhbGxlZCcsIEluc3RhbGxlZCkgdGhlbgogICAgICAgIGlmIEluc3RhbGxlZCA9IDEgdGhlbiBFeGl0OwogICAgZW5kOwogICAgaWYgQ29kZSA9IDMwMTAgdGhlbgogICAgICBSZXN1bHQgOj0gJ0EgcHJlcmVxdWlzaXRlIHJlcXVpcmVzIGEgV2luZG93cyByZXN0YXJ0LiBSZXN0YXJ0IFdpbmRvd3MgYW5kIHJ1biB0aGlzIGluc3RhbGxlciBhZ2Fpbi4nCiAgICBlbHNlCiAgICAgIFJlc3VsdCA6PSAnUHJlcmVxdWlzaXRlICcgKyBOYW1lICsgJyBmYWlsZWQgd2l0aCBleGl0IGNvZGUgJyArIEludFRvU3RyKENvZGUpICsgJy4gQXBwIGluc3RhbGxhdGlvbiBzdG9wcGVkLic7CiAgZmluYWxseQogICAgRGVwZW5kZW5jeVBhZ2UuSGlkZTsKICBlbmQ7CmVuZDsKCmZ1bmN0aW9uIFByZXBhcmVUb0luc3RhbGwodmFyIE5lZWRzUmVzdGFydDogQm9vbGVhbik6IFN0cmluZzsKYmVnaW4KICBpZiBEZXBlbmRlbmN5UGFnZSA9IG5pbCB0aGVuCiAgICBEZXBlbmRlbmN5UGFnZSA6PSBDcmVhdGVPdXRwdXRNYXJxdWVlUHJvZ3Jlc3NQYWdlKAogICAgICAnUHJlcGFyaW5nIE1pbGxpdG9wIFRWJywgJ0luc3RhbGxpbmcgcmVxdWlyZWQgV2luZG93cyBjb21wb25lbnRzJyk7CiAgUmVzdWx0IDo9IEluc3RhbGxQcmVyZXF1aXNpdGUoJ1ZDX3JlZGlzdC54NjQuZXhlJywKICAgICcvaW5zdGFsbCAvcXVpZXQgL25vcmVzdGFydCcsCiAgICAnUHJlcGFyaW5nIE1pY3Jvc29mdCBWaXN1YWwgQysrIFJ1bnRpbWUnLCBUcnVlKTsKICBpZiBSZXN1bHQgPD4gJycgdGhlbiBFeGl0OwogIGlmIE1hY2hpbmVXZWJWaWV3Mkluc3RhbGxlZCB0aGVuCiAgYmVnaW4KICAgIExvZygnV2ViVmlldzIgc2tpcHBlZDogbWFjaGluZS13aWRlIEV2ZXJncmVlbiBSdW50aW1lIGlzIHJlZ2lzdGVyZWQuJyk7CiAgICBSZXN1bHQgOj0gJyc7CiAgZW5kCiAgZWxzZQogICAgUmVzdWx0IDo9IEluc3RhbGxQcmVyZXF1aXNpdGUoJ01pY3Jvc29mdEVkZ2VXZWJWaWV3MlJ1bnRpbWVJbnN0YWxsZXJYNjQuZXhlJywKICAgICAgJy9zaWxlbnQgL2luc3RhbGwnLAogICAgICAnSW5zdGFsbGluZyBNaWNyb3NvZnQgRWRnZSBXZWJWaWV3MiBSdW50aW1lJywgRmFsc2UpOwplbmQ7CgpmdW5jdGlvbiBCcm93c2VyUHJlcGFyZWQ6IEJvb2xlYW47CmJlZ2luCiAgUmVzdWx0IDo9IEJyb3dzZXJQcmVwYXJhdGlvblBhc3NlZDsKZW5kOwoKcHJvY2VkdXJlIEN1clN0ZXBDaGFuZ2VkKEN1clN0ZXA6IFRTZXR1cFN0ZXApOwp2YXIKICBDb2RlOiBJbnRlZ2VyOwogIFN0YXJ0ZWQ6IEJvb2xlYW47CmJlZ2luCiAgaWYgQ3VyU3RlcCA9IHNzSW5zdGFsbCB0aGVuCiAgICBXaXphcmRGb3JtLlN0YXR1c0xhYmVsLkNhcHRpb24gOj0gJ0luc3RhbGxpbmcgTUlMTElUT1BUViBhcHBsaWNhdGlvbiBmaWxlcy4uLic7CiAgaWYgQ3VyU3RlcCA9IHNzUG9zdEluc3RhbGwgdGhlbgogIGJlZ2luCiAgICBCcm93c2VyUHJlcGFyYXRpb25QYXNzZWQgOj0gRmFsc2U7CiAgICAvLyBUaGUgYXBwLW93bmVkIEZpcmVmb3ggaXMgb3B0aW9uYWwgbm93OiB0aGUgYXBwIGhhbmRsZXMgbWVkaWEgaXRzZWxmLgogICAgLy8gVHJ5IG9uY2UsIG5ldmVyIGJsb2NrIG9yIGFib3J0IHRoZSBpbnN0YWxsLCBhbmQgcmVjb3JkIHdoeSBpdCBmYWlsZWQKICAgIC8vIHNvIHRoZSBhcHAgdXBkYXRlIGFsd2F5cyBsYW5kcy4KICAgIFdpemFyZEZvcm0uU3RhdHVzTGFiZWwuQ2FwdGlvbiA6PSAnQ2hlY2tpbmcgb3B0aW9uYWwgYnJvd3NlciBjb21wb25lbnRzLi4uJzsKICAgIHRyeQogICAgICBTdGFydGVkIDo9IEV4ZWNBc09yaWdpbmFsVXNlcigKICAgICAgICBFeHBhbmRDb25zdGFudCgne3N5c31cV2luZG93c1Bvd2VyU2hlbGxcdjEuMFxwb3dlcnNoZWxsLmV4ZScpLAogICAgICAgICctTm9Qcm9maWxlIC1Ob25JbnRlcmFjdGl2ZSAtRXhlY3V0aW9uUG9saWN5IEJ5cGFzcyAtRmlsZSAiJyArCiAgICAgICAgRXhwYW5kQ29uc3RhbnQoJ3thcHB9XGJyb3dzZXItc2V0dXBcZmlyZWZveF9pbnN0YWxsX3ByZXBhcmUucHMxJykgKwogICAgICAgICciIC1JbnN0YWxsZXJBcHByb3ZlZCcsICcnLCBTV19ISURFLCBld1dhaXRVbnRpbFRlcm1pbmF0ZWQsIENvZGUpOwogICAgICBpZiBTdGFydGVkIGFuZCAoQ29kZSA9IDApIHRoZW4KICAgICAgICBCcm93c2VyUHJlcGFyYXRpb25QYXNzZWQgOj0gVHJ1ZQogICAgICBlbHNlCiAgICAgIGJlZ2luCiAgICAgICAgTG9nKCdPcHRpb25hbCBGaXJlZm94IHByZXBhcmF0aW9uIHNraXBwZWQuIFN0YXJ0ZWQ9JyArIEludFRvU3RyKE9yZChTdGFydGVkKSkgKyAnIEV4aXRDb2RlPScgKyBJbnRUb1N0cihDb2RlKSk7CiAgICAgICAgU2F2ZVN0cmluZ1RvRmlsZShFeHBhbmRDb25zdGFudCgne2FwcH1cYnJvd3Nlci1wcmVwYXJlLXNraXBwZWQudHh0JyksCiAgICAgICAgICAnT3B0aW9uYWwgRmlyZWZveCBwcmVwYXJhdGlvbiBkaWQgbm90IHJ1bi4gU3RhcnRlZD0nICsgSW50VG9TdHIoT3JkKFN0YXJ0ZWQpKSArCiAgICAgICAgICAnIEV4aXRDb2RlPScgKyBJbnRUb1N0cihDb2RlKSArICMxMyMxMCwgRmFsc2UpOwogICAgICBlbmQ7CiAgICBleGNlcHQKICAgICAgTG9nKCdPcHRpb25hbCBGaXJlZm94IHByZXBhcmF0aW9uIHJhaXNlZDogJyArIEdldEV4Y2VwdGlvbk1lc3NhZ2UpOwogICAgZW5kOwogIGVuZDsKZW5kOwo='))
[System.IO.File]::WriteAllText($iss,$template,$utf8)
& $InnoCompiler "/DBundleDir=$bundle" "/DPrereqDir=$prereq" "/DOutputFolder=$output" "/DReleaseVersion=$Version" "/DReleaseBuild=$Build" "/DBrowserNotice=$browserNotice" $iss
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed. Send the compiler output.' }
$exe = Join-Path $output "Millitop-TV-$Version-build-$Build-windows-x64.exe"
if (-not (Test-Path -LiteralPath $exe)) { throw 'Expected installer was not produced.' }
$metadata = [ordered]@{
    version=$Version; build=$Build; sha256=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant();
    sizeBytes=(Get-Item -LiteralPath $exe).Length; notes=''; installerUrl='';
    signingStatus=(Get-AuthenticodeSignature -LiteralPath $exe).Status.ToString()
}
$metadata | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $output 'release-metadata.json') -Encoding UTF8
Write-Host "`nINSTALLER_BUILD_COMPLETE" -ForegroundColor Green
Write-Host "Installer: $exe"
Write-Host "Metadata: $(Join-Path $output 'release-metadata.json')"
Write-Warning 'Development installer only. Not code-signed or clean-machine tested. Do not publish or enable a release yet.'

if ($ResultFile) {
    $result = [ordered]@{installer=$exe;version=$Version;build=$Build;metadata=(Join-Path $output 'release-metadata.json')}
    [IO.File]::WriteAllText($ResultFile,($result|ConvertTo-Json),(New-Object Text.UTF8Encoding($false)))
}
