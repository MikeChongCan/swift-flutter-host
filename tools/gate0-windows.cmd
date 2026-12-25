@echo off
rem Builds the gate 0 app for Windows. usage: tools\gate0-windows.cmd <release or debug>
rem SWIFT_FLAGS: more flags for Swift, for example debug information.
rem needs: Swift 6.4.4, Flutter 3.50.1 and Rust 1.99.1 in PATH, SWIFT_RUNTIME = folder with swiftCore.dll
setlocal
cd /d "%~dp0..\tests\gate0"
call "%~dp0windows-swift.cmd" swift app gate0 %SWIFT_FLAGS% || exit /b 1
cd app
call flutter build windows --%1 || exit /b 1
dir /b build\windows\x64\runner
