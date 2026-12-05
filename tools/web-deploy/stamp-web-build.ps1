# Give every build its own script URLs. Cloudflare adds a ~11 hour browser cache to .js files,
# so with fixed names people kept running the previous build (old Live TV/player code) long after a deploy.
# index.html itself is never cached, so a reload picks up the new URLs at once.
param([Parameter(Mandatory)][string]$Dir)
$ErrorActionPreference = 'Stop'
$main = Join-Path $Dir 'main.dart.js'
$boot = Join-Path $Dir 'flutter_bootstrap.js'
$index = Join-Path $Dir 'index.html'
foreach ($f in $main, $boot, $index) { if (-not (Test-Path $f)) { throw "Missing $f" } }
$v = (Get-FileHash $main -Algorithm SHA256).Hash.Substring(0, 12).ToLower()
$utf8 = New-Object Text.UTF8Encoding($false)
$b = [IO.File]::ReadAllText($boot)
$b2 = [regex]::Replace($b, '"mainJsPath":"main\.dart\.js(\?v=[0-9a-f]+)?"', "`"mainJsPath`":`"main.dart.js?v=$v`"")
if ($b2 -eq $b -and $b -notmatch [regex]::Escape("main.dart.js?v=$v")) { throw 'flutter_bootstrap.js has no mainJsPath to stamp (Flutter changed its loader?).' }
[IO.File]::WriteAllText($boot, $b2, $utf8)
$bv = (Get-FileHash $boot -Algorithm SHA256).Hash.Substring(0, 12).ToLower()
$i = [IO.File]::ReadAllText($index)
$i2 = [regex]::Replace($i, 'src="flutter_bootstrap\.js(\?v=[0-9a-f]+)?"', "src=`"flutter_bootstrap.js?v=$bv`"")
if ($i2 -notmatch [regex]::Escape("flutter_bootstrap.js?v=$bv")) { throw 'index.html has no flutter_bootstrap.js script tag to stamp.' }
[IO.File]::WriteAllText($index, $i2, $utf8)
Write-Host "OK: stamped build (main.dart.js?v=$v, flutter_bootstrap.js?v=$bv)" -ForegroundColor Green