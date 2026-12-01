$ErrorActionPreference = "Stop"

Write-Host "=== Backend tests (gradle test) ===" -ForegroundColor Cyan
Push-Location "$PSScriptRoot\..\backend"
gradle test
Pop-Location

Write-Host "=== Flutter static analysis (flutter analyze) ===" -ForegroundColor Cyan
Push-Location "$PSScriptRoot\..\mobile"
flutter analyze
Write-Host "=== Flutter tests (flutter test) ===" -ForegroundColor Cyan
flutter test
Pop-Location

Write-Host "ALL CHECKS PASSED!" -ForegroundColor Green
