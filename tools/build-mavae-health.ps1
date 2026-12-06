# Builds the Mavae Health Android app (Galaxy Watch -> Health Connect -> Home Hub Fitness).
#
#   powershell -ExecutionPolicy Bypass -File tools\build-mavae-health.ps1
#
# First run creates the Android project with `flutter create`, then this script sets
# the Health Connect permissions, the launcher name and Android versions it needs.
# The APK is copied to your Desktop as MavaeHealth.apk.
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
  'health.READ_HEALTH_DATA_HISTORY') | ForEach-Object { "    <uses-permission android:name=`"android.permission.$_`"/>" }
$xml = @"
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
$($perms -join "`n")
    <application
        android:label="Mavae Health"
        android:name="`${applicationName}"
        android:icon="@mipmap/ic_launcher">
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
        <meta-data android:name="flutterEmbedding" android:value="2"/>
    </application>
    <queries>
        <package android:name="com.google.android.apps.healthdata"/>
        <intent>
            <action android:name="androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE"/>
        </intent>
        <intent>
            <action android:name="android.intent.action.PROCESS_TEXT"/>
            <data android:mimeType="text/plain"/>
        </intent>
    </queries>
</manifest>
"@
Set-Content -Path $manifest -Value $xml -Encoding UTF8

# Health Connect needs a FragmentActivity for its permission screen (Android 14+).
$main = Get-ChildItem -Path (Join-Path $app 'android\app\src\main') -Recurse -Filter 'MainActivity.kt' | Select-Object -First 1
if (-not $main) { throw 'MainActivity.kt not found' }
$pkg = (Select-String -Path $main.FullName -Pattern '^package\s+(\S+)').Matches[0].Groups[1].Value
Set-Content -Path $main.FullName -Encoding UTF8 -Value @"
package $pkg

import io.flutter.embedding.android.FlutterFragmentActivity

class MainActivity : FlutterFragmentActivity()
"@

# Health Connect needs Android 9+ (API 28) and a recent compile SDK.
$gradle = Join-Path $app 'android\app\build.gradle.kts'
if (Test-Path $gradle) {
  $g = Get-Content $gradle -Raw
  $g = $g -replace 'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = 28'
  $g = $g -replace 'compileSdk\s*=\s*flutter\.compileSdkVersion', 'compileSdk = 36'
  Set-Content -Path $gradle -Value $g -Encoding UTF8 -NoNewline
}

Write-Host '== Building'
flutter pub get | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed - paste this to Claude' }
flutter build apk --release | Out-Host
if ($LASTEXITCODE -ne 0) { throw 'The build failed - paste the output to Claude' }
$apk = Join-Path $app 'build\app\outputs\flutter-apk\app-release.apk'
$dest = Join-Path ([Environment]::GetFolderPath('Desktop')) 'MavaeHealth.apk'
Copy-Item $apk $dest -Force
Write-Host ''
Write-Host "Done: $dest"
Write-Host 'Copy it to your phone and install it (see mavae_health\README.md for the phone setup).'
