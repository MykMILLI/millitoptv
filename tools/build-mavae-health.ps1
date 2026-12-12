# Builds Mavae for Android: the family assistant on the phone (alarms, timers, calls, texts,
# directions, apps, flashlight, volume, music, Do Not Disturb), Home Hub in tabs (Messages, Hub,
# Fitness), video calls and messages that reach you with the app closed, a walkie-talkie, and
# Galaxy Watch health sync.
#
#   powershell -ExecutionPolicy Bypass -File tools\build-mavae-health.ps1
#   powershell -ExecutionPolicy Bypass -File tools\build-mavae-health.ps1 -NoPublish   (build only)
#
# Each build gets the next build number, and is then published to Home Hub (over the same SSH
# connection the Hub deploy uses): every phone with Mavae sees "Mavae has an update" and installs it
# on a yes. Release notes: -Notes "What changed".
#
# First run creates the Android project with `flutter create`, then this script sets
# the Health Connect permissions, the launcher name and Android versions it needs.
# The APK is copied to your Desktop as Mavae.apk. Upload it in Home Hub (Fitness → ⚙️ Connect)
# and everyone downloads it from there.
param(
  [switch]$NoPublish,
  [string]$Notes = '',
  [string]$HostAlias = 'mfin-225',              # Home Hub's server (scripts\deploy-225.ps1 in the Hub repo)
  [string]$RemoteDir = '/opt/homehub'
)
$ErrorActionPreference = 'Stop'
$app = Join-Path $PSScriptRoot '..\mavae_health'
$app = (Resolve-Path $app).Path
Set-Location $app
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter is not on PATH. Open the same terminal you use to build MILLITOP TV.' }

if (-not (Test-Path (Join-Path $app 'android'))) {
  Write-Host '== Creating the Android project (first time only)'
  flutter create --platforms=android --org net.millitop --project-name mavae_health . | Out-Host
  if ($LASTEXITCODE -ne 0) { throw 'flutter create failed' }
}

Write-Host '== Health Connect setup'
$manifest = Join-Path $app 'android\app\src\main\AndroidManifest.xml'
$perms = @('INTERNET', 'health.READ_EXERCISE', 'health.READ_STEPS', 'health.READ_DISTANCE', 'health.READ_ACTIVE_CALORIES_BURNED',
  'health.READ_TOTAL_CALORIES_BURNED', 'health.READ_HEART_RATE', 'health.READ_RESTING_HEART_RATE', 'health.READ_SLEEP',
  'health.READ_WEIGHT', 'health.READ_BODY_FAT', 'health.READ_NUTRITION', 'health.READ_HEALTH_DATA_IN_BACKGROUND',
  'health.READ_HEALTH_DATA_HISTORY',
  'health.READ_BODY_WATER_MASS', 'health.READ_LEAN_BODY_MASS', 'health.READ_BONE_MASS', 'health.READ_HEIGHT', 'health.READ_BASAL_METABOLIC_RATE',
  'health.READ_OXYGEN_SATURATION', 'health.READ_HEART_RATE_VARIABILITY', 'health.READ_RESPIRATORY_RATE', 'health.READ_VO2_MAX', 'health.READ_BODY_TEMPERATURE',
  'health.READ_BLOOD_PRESSURE', 'health.READ_BLOOD_GLUCOSE', 'health.READ_HYDRATION', 'health.READ_FLOORS_CLIMBED', 'RECORD_AUDIO', 'READ_CONTACTS', 'CALL_PHONE', 'ACCESS_NOTIFICATION_POLICY',
  'MODIFY_AUDIO_SETTINGS', 'VIBRATE', 'CAMERA', 'POST_NOTIFICATIONS', 'USE_FULL_SCREEN_INTENT', 'FOREGROUND_SERVICE',
  'FOREGROUND_SERVICE_SPECIAL_USE', 'RECEIVE_BOOT_COMPLETED', 'REQUEST_IGNORE_BATTERY_OPTIMIZATIONS', 'WAKE_LOCK',
  'REQUEST_INSTALL_PACKAGES') | ForEach-Object { "    <uses-permission android:name=`"android.permission.$_`"/>" }
$perms += '    <uses-permission android:name="com.android.alarm.permission.SET_ALARM"/>'
$perms += '    <uses-feature android:name="android.hardware.camera" android:required="false"/>'
# Bluetooth for the treadmill and heart-rate straps (Home Hub Fitness in the app; android_src\BleBridge.kt)
$perms += '    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation"/>'
$perms += '    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT"/>'
$perms += '    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30"/>'
$perms += '    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30"/>'
$perms += '    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30"/>'
$perms += '    <uses-feature android:name="android.hardware.bluetooth_le" android:required="false"/>'
$utf8 = New-Object System.Text.UTF8Encoding $false   # UTF-8 without a BOM (Kotlin and Gradle files)
$xml = @"
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
$($perms -join "`n")
    <application
        android:label="Mavae"
        android:name="`${applicationName}"
        android:icon="@mipmap/ic_launcher"
        android:usesCleartextTraffic="true">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:taskAffinity=""
            android:theme="@style/LaunchTheme"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode"
            android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize">
            <meta-data android:name="io.flutter.embedding.android.NormalTheme" android:resource="@style/NormalTheme"/>
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
            <intent-filter>
                <action android:name="androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE"/>
            </intent-filter>
            <!-- Mavae as the phone's assistant: Settings > Apps > Default apps > Digital assistant app. Then the
                 Galaxy side key (set to "Digital assistant" under Advanced features > Side button) or a long
                 press on Home opens her already listening. -->
            <intent-filter>
                <action android:name="android.intent.action.ASSIST"/>
                <category android:name="android.intent.category.DEFAULT"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VOICE_COMMAND"/>
                <category android:name="android.intent.category.DEFAULT"/>
            </intent-filter>
            <!-- Pairing: Home Hub's QR code opens mavae://connect?server=...&code=... -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW"/>
                <category android:name="android.intent.category.DEFAULT"/>
                <category android:name="android.intent.category.BROWSABLE"/>
                <data android:scheme="mavae" android:host="connect"/>
            </intent-filter>
            <!-- The app reads the pairing link itself; don't let Flutter treat it as a page route. -->
            <meta-data android:name="flutter_deeplinking_enabled" android:value="false"/>
        </activity>
        <activity-alias
            android:name="ViewPermissionUsageActivity"
            android:exported="true"
            android:targetActivity=".MainActivity"
            android:permission="android.permission.START_VIEW_PERMISSION_USAGE">
            <intent-filter>
                <action android:name="android.intent.action.VIEW_PERMISSION_USAGE"/>
                <category android:name="android.intent.category.HEALTH_PERMISSIONS"/>
            </intent-filter>
        </activity-alias>
        <!-- Food photos: the camera app saves the picture into the app's cache through this. -->
        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="`${applicationId}.mavae.files"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data android:name="android.support.FILE_PROVIDER_PATHS" android:resource="@xml/mavae_files"/>
        </provider>
        <!-- Home Hub calls ring the phone when Mavae is closed (android_src\CallWatchService.kt). -->
        <service
            android:name=".CallWatchService"
            android:exported="false"
            android:foregroundServiceType="specialUse">
            <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="Rings the phone for family video and voice calls from the family's own Home Hub server"/>
        </service>
        <receiver android:name=".CallWatchBoot" android:exported="false">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
            </intent-filter>
        </receiver>
        <meta-data android:name="flutterEmbedding" android:value="2"/>
    </application>
    <queries>
        <package android:name="com.google.android.apps.healthdata"/>
        <intent>
            <action android:name="androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE"/>
        </intent>
        <intent>
            <action android:name="android.intent.action.MAIN"/>
            <category android:name="android.intent.category.LAUNCHER"/>
        </intent>
        <intent>
            <action android:name="android.speech.RecognitionService"/>
        </intent>
        <package android:name="com.google.android.apps.maps"/>
        <intent>
            <action android:name="android.intent.action.PROCESS_TEXT"/>
            <data android:mimeType="text/plain"/>
        </intent>
    </queries>
</manifest>
"@
[IO.File]::WriteAllText($manifest, $xml, $utf8)
$xmlDir = Join-Path $app 'android\app\src\main\res\xml'
New-Item -ItemType Directory -Force -Path $xmlDir | Out-Null
[IO.File]::WriteAllText((Join-Path $xmlDir 'mavae_files.xml'), "<?xml version=`"1.0`" encoding=`"utf-8`"?>`n<paths><cache-path name=`"photos`" path=`"photos/`"/><cache-path name=`"updates`" path=`"updates/`"/></paths>`n", $utf8)

# Mavae's hands on the phone (and the FragmentActivity Health Connect needs): android_src\MainActivity.kt
$main = Get-ChildItem -Path (Join-Path $app 'android\app\src\main') -Recurse -Filter 'MainActivity.kt' | Select-Object -First 1
if (-not $main) { throw 'MainActivity.kt not found' }
$pkg = (Select-String -Path $main.FullName -Pattern '^package\s+(\S+)').Matches[0].Groups[1].Value
$kt = [IO.File]::ReadAllText((Join-Path $app 'android_src\MainActivity.kt'), $utf8) -replace '__PACKAGE__', $pkg
[IO.File]::WriteAllText($main.FullName, $kt, $utf8)
# The rest sits next to it: the call / walkie-talkie / notices watcher, and Home Hub requests, recording and updates.
Get-ChildItem -Path (Join-Path $app 'android_src') -Filter '*.kt' | Where-Object { $_.Name -ne 'MainActivity.kt' } | ForEach-Object {
  $code = [IO.File]::ReadAllText($_.FullName, $utf8) -replace '__PACKAGE__', $pkg
  [IO.File]::WriteAllText((Join-Path $main.DirectoryName $_.Name), $code, $utf8)
}

# Mavae's own launcher icon (not Flutter's default): android_src\icons\mipmap-*\ic_launcher.png
$iconSrc = Join-Path $app 'android_src\icons'
if (Test-Path $iconSrc) {
  Get-ChildItem -Path $iconSrc -Directory | ForEach-Object {
    $to = Join-Path $app ('android\app\src\main\res\' + $_.Name)
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    Copy-Item (Join-Path $_.FullName '*') $to -Force
  }
}

# Health Connect needs Android 9+ (API 28) to run and the newest SDK (37) to build.
$gradle = Join-Path $app 'android\app\build.gradle.kts'
if (Test-Path $gradle) {
  $g = [IO.File]::ReadAllText($gradle, $utf8).TrimStart([char]0xFEFF)
  $g = $g -replace 'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 28'
  $g = $g -replace 'compileSdk\s*=\s*(flutter\.compileSdkVersion|\d+)', 'compileSdk = 37'   # Health Connect needs Android SDK 37
  if ($g -notmatch 'androidx\.core:core-ktx') { $g += "`ndependencies {`n    implementation(`"androidx.core:core-ktx:1.13.1`")`n}`n" }
  # Barcode scanning (Google's code scanner) and the camera / gallery results for food photos.
  foreach ($dep in @('com.google.android.gms:play-services-code-scanner:16.1.0', 'androidx.activity:activity-ktx:1.9.3')) {
    $name = $dep.Substring(0, $dep.LastIndexOf(':'))
    if ($g -notmatch [regex]::Escape($name)) { $g = $g -replace 'implementation\("androidx\.core:core-ktx:1\.13\.1"\)', "implementation(`"androidx.core:core-ktx:1.13.1`")`n    implementation(`"$dep`")" }
  }
  [IO.File]::WriteAllText($gradle, $g, $utf8)
}
$props = Join-Path $app 'android\gradle.properties'
if ((Test-Path $props) -and -not (Select-String -Path $props -Pattern 'suppressUnsupportedCompileSdk' -Quiet)) {
  Add-Content -Path $props -Value 'android.suppressUnsupportedCompileSdk=37'   # this Android Gradle plugin only "recommends" up to 36
}

# Every build gets the next build number, so phones know it's newer.
$pubspec = Join-Path $app 'pubspec.yaml'
$spec = [IO.File]::ReadAllText($pubspec, $utf8)
$m = [regex]::Match($spec, '(?m)^version:\s*([0-9.]+)\+(\d+)\s*$')
if (-not $m.Success) { throw 'pubspec.yaml needs a version like 1.4.0+5' }
$versionName = $m.Groups[1].Value
$build = [int]$m.Groups[2].Value + 1
$spec = $spec.Substring(0, $m.Index) + "version: $versionName+$build" + $spec.Substring($m.Index + $m.Length)
[IO.File]::WriteAllText($pubspec, $spec, $utf8)
Write-Host "== Version $versionName (build $build)"

Write-Host '== Building'
flutter pub get | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed - paste this to Claude' }
$log = Join-Path $app 'build.log'
$ErrorActionPreference = 'Continue'   # Gradle prints warnings on stderr; don't stop on them
flutter build apk --release 2>&1 | ForEach-Object { if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { "$_" } } | Tee-Object -FilePath $log | Out-Host
$code = $LASTEXITCODE
$ErrorActionPreference = 'Stop'
if ($code -ne 0) { throw "The build failed. Claude can read the full log in $log - just say 'build failed'." }
$apk = Join-Path $app 'build\app\outputs\flutter-apk\app-release.apk'
$dest = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Mavae.apk'
Copy-Item $apk $dest -Force
Write-Host ''
Write-Host "Built: $dest"

if ($NoPublish) {
  Write-Host 'Not published (-NoPublish). Upload it in Home Hub: Fitness -> Connect -> Upload the app.'
  return
}
Write-Host "== Publishing to Home Hub ($HostAlias)"
$sha = (Get-FileHash -Algorithm SHA256 $dest).Hash.ToLower()
$size = (Get-Item $dest).Length
$meta = Join-Path $env:TEMP 'mavae-android.json'
$info = [ordered]@{ version = $versionName; build = $build; sha256 = $sha; size = $size; notes = $Notes; built_at = (Get-Date).ToUniversalTime().ToString('o') }
[IO.File]::WriteAllText($meta, ($info | ConvertTo-Json -Compress), $utf8)
$ErrorActionPreference = 'Continue'
scp $dest "$HostAlias`:/tmp/mavae-android.apk"
$up1 = $LASTEXITCODE
scp $meta "$HostAlias`:/tmp/mavae-android.json"
$up2 = $LASTEXITCODE
if ($up1 -eq 0 -and $up2 -eq 0) {
  # The app first, then its version: phones only see the update once the file it describes is in place.
  ssh $HostAlias "set -e; d=$RemoteDir/uploads/apps; mkdir -p `$d; mv /tmp/mavae-android.apk `$d/mavae-android.apk.part; mv `$d/mavae-android.apk.part `$d/mavae-android.apk; mv /tmp/mavae-android.json `$d/mavae-android.json; ls -l `$d"
  $up3 = $LASTEXITCODE
}
$ErrorActionPreference = 'Stop'
if ($up1 -ne 0 -or $up2 -ne 0 -or $up3 -ne 0) {
  Write-Host "Publishing didn't finish - paste this to Claude. (The app is on your Desktop; you can upload it in Home Hub: Fitness -> Connect.)"
  exit 1
}
Write-Host ''
Write-Host "Done: Mavae $versionName (build $build) is on Home Hub. Phones with Mavae will offer the update."
Write-Host 'First time only: install this one by hand (Fitness -> Connect, or the QR code). After that, updates come by themselves.'
