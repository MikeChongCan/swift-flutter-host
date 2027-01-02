@echo off
rem Builds a Swift package's DLL for Windows x64 and puts it, with Swift's runtime, in a Flutter app's windows\swift-libraries.
rem usage: tools\windows-swift.cmd <swift package> <flutter app> <product> [swift build arguments]
rem needs: Swift from versions.env in PATH, SWIFT_RUNTIME = folder with swiftCore.dll, and from the source also Rust.
rem In an unpacked archive (docs/prebuilt.md) the package gets the ready modules of the archive.
setlocal
set "PACKAGE=%~f1"
set "APP=%~f2"
set PRODUCT=%3
set ARGUMENTS=
:next
if "%~4"=="" goto start
set ARGUMENTS=%ARGUMENTS% %4
shift /4
goto next

:start
if exist "%~dp0..\manifest.json" goto prebuilt
cd /d "%~dp0..\hostnet\rust"
if not defined CARGO_TARGET_DIR set "CARGO_TARGET_DIR=%CD%\target"
call cargo build --release --lib --locked || exit /b 1
set BUILD=--package-path "%PACKAGE%" -c release
set LINK=-Xlinker "/LIBPATH:%CARGO_TARGET_DIR%\release"
goto build

:prebuilt
rem Writes toolset.json for this folder and prints the build folder, or stops when Swift is not the archive's.
set SCRATCH=
for /f "usebackq delims=" %%p in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows-prebuilt.ps1" "%PACKAGE%"`) do set "SCRATCH=%%p"
if not defined SCRATCH exit /b 1
set BUILD=--package-path "%PACKAGE%" -c release --scratch-path "%SCRATCH%" --toolset "%SCRATCH%\toolset.json"
set LINK=

:build
set BIN=
for /f "delims=" %%p in ('swift build %BUILD% --show-bin-path') do set "BIN=%%p"
if not defined BIN exit /b 1
rem SwiftPM does not see when only the Rust library is new.
if exist "%BIN%\%PRODUCT%.dll" del "%BIN%\%PRODUCT%.dll"
rem CI supplies Python. Apps outside CI still need only Swift and Flutter.
if defined SF_WATCH_PLANNING (
  python "%~dp0windows_plan.py" %BUILD% --product %PRODUCT% %LINK% %ARGUMENTS% || exit /b 1
) else (
  call swift build %BUILD% --product %PRODUCT% %LINK% %ARGUMENTS% || exit /b 1
)
if exist "%APP%\windows\swift-libraries" rmdir /s /q "%APP%\windows\swift-libraries"
mkdir "%APP%\windows\swift-libraries"
copy /y "%BIN%\*.dll" "%APP%\windows\swift-libraries\" >nul || exit /b 1
copy /y "%SWIFT_RUNTIME%\*.dll" "%APP%\windows\swift-libraries\" >nul || exit /b 1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows-time-zones.ps1" "%APP%\windows\swift-libraries" || exit /b 1
