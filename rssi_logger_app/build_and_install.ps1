$env:JAVA_HOME = "C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot"
$env:ANDROID_HOME = "C:\Android\Sdk"
$env:ANDROID_SDK_ROOT = "C:\Android\Sdk"
$env:Path = "C:\Program Files\Microsoft\jdk-17.0.20.101-hotspot\bin;C:\Android\Sdk\cmdline-tools\latest\bin;C:\Android\Sdk\platform-tools;V:\CollegeWork\Development\flutter\bin;$env:Path"

$adb = "C:\Android\Sdk\platform-tools\adb.exe"

Write-Host "=== 1. Checking ADB Devices ==="
& $adb devices -l

Write-Host "`n=== 2. Building Debug APK for Realme Narzo 50 Pro 5G ==="
if ($env:GEMINI_API_KEY) {
    & 'V:\College Work\Development\flutter\bin\flutter.bat' build apk --debug --dart-define="GEMINI_API_KEY=$env:GEMINI_API_KEY"
} else {
    & 'V:\College Work\Development\flutter\bin\flutter.bat' build apk --debug
}

Write-Host "`n=== 3. Installing APK onto Phone ==="
$apkPath = "build\app\outputs\flutter-apk\app-debug.apk"
if (Test-Path $apkPath) {
    Write-Host "APK found at $apkPath. Installing via ADB..."
    & $adb -s YLIB8TBY7PGEA6FQ install -r -d $apkPath
    
    Write-Host "`n=== 4. Launching RailNav App on Phone ==="
    & $adb -s YLIB8TBY7PGEA6FQ shell am start -n com.railnav.rssi_logger_app/.MainActivity
    
    Write-Host "`n=== 5. Checking if Process is Running ==="
    & $adb -s YLIB8TBY7PGEA6FQ shell "ps -A | grep railnav"
    Write-Host "`n=== SUCCESS: Updated app installed and launched! ==="
} else {
    Write-Error "APK was not generated at $apkPath."
}
