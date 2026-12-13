param(
    [string]$AppVersion = "0.6.0",
    [int]$BuildNumber = 6,
    [string]$ApiUrl = "http://localhost:8080/api/v1"
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot

Push-Location (Join-Path $RootDir "mobile")
try {
    flutter build apk --release `
        --dart-define="APP_VERSION=$AppVersion" `
        --dart-define="BUILD_NUMBER=$BuildNumber" `
        --dart-define="API_URL=$ApiUrl"
} finally {
    Pop-Location
}

$ReleasesDir = Join-Path $RootDir "backend\data\releases"
New-Item -ItemType Directory -Force -Path $ReleasesDir | Out-Null
Copy-Item -Force `
    (Join-Path $RootDir "mobile\build\app\outputs\flutter-apk\app-release.apk") `
    (Join-Path $ReleasesDir "streets-tracker-latest.apk")

Write-Host "Built and published APK to $ReleasesDir\streets-tracker-latest.apk"
