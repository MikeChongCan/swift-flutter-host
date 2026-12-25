@echo off
rem Builds the gate 0 app for Windows. usage: tools\gate0-windows.cmd <release or debug>
rem SWIFT_FLAGS: more flags for Swift, for example debug information.
rem needs: Swift 6.4.4, Flutter 3.50.1 and Rust 1.99.1 in PATH, SWIFT_RUNTIME = folder with swiftCore.dll
setlocal
set MODE=%1
cd /d %~dp0..\hostnet\rust
if not defined CARGO_TARGET_DIR set CARGO_TARGET_DIR=%CD%\target
call cargo build --release --lib --locked || exit /b 1
cd /d %~dp0..\tests\gate0
set LINK_RUST=-Xlinker /LIBPATH:%CARGO_TARGET_DIR%\release
for /f "delims=" %%p in ('swift build --package-path swift -c release --show-bin-path') do set BIN=%%p
rem SwiftPM does not see when only the Rust library is new.
if exist "%BIN%\gate0.dll" del "%BIN%\gate0.dll"
call swift build --package-path swift -c release --product gate0 %LINK_RUST% %SWIFT_FLAGS% || exit /b 1
if exist app\windows\swift-libraries rmdir /s /q app\windows\swift-libraries
mkdir app\windows\swift-libraries
copy /y "%BIN%\*.dll" app\windows\swift-libraries\ >nul || exit /b 1
copy /y "%SWIFT_RUNTIME%\*.dll" app\windows\swift-libraries\ >nul || exit /b 1
cd app
call flutter build windows --%MODE% || exit /b 1
dir /b build\windows\x64\runner
