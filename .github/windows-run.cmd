@echo off
rem Runs a command with Microsoft's compiler and a short PATH. The runner's own is so long that batch files fail, and it has Git's link.exe
rem before Microsoft's. usage: .github\windows-run.cmd <command> (after .github/actions/setup-windows, which sets TOOLS)
set "PATH=%TOOLS%%SystemRoot%\System32;%SystemRoot%;%SystemRoot%\System32\WindowsPowerShell\v1.0;%ProgramFiles%\Git\cmd"
for /f "usebackq delims=" %%v in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -property installationPath`) do set "VS=%%v"
call "%VS%\Common7\Tools\VsDevCmd.bat" -arch=x64 -host_arch=x64 -no_logo || exit /b 1
where link.exe
call %*
exit /b %ERRORLEVEL%
