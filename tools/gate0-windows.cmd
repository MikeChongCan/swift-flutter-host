@echo off
rem Builds the gate 0 app for Windows. usage: tools\gate0-windows.cmd <release or debug>
rem needs: Swift 6.4.4 and Flutter 3.50.1 in PATH, SWIFT_RUNTIME = folder with swiftCore.dll
setlocal
set MODE=%1
cd /d %~dp0..\tests\gate0
call swift build --package-path swift -c release --product gate0 || exit /b 1
for /f "delims=" %%p in ('swift build --package-path swift -c release --show-bin-path') do set BIN=%%p
if exist app\windows\swift-libraries rmdir /s /q app\windows\swift-libraries
mkdir app\windows\swift-libraries
copy /y "%BIN%\*.dll" app\windows\swift-libraries\ >nul || exit /b 1
copy /y "%SWIFT_RUNTIME%\*.dll" app\windows\swift-libraries\ >nul || exit /b 1
cd app
call flutter build windows --%MODE% || exit /b 1
dir /b build\windows\x64\runner
