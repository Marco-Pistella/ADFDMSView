@echo off
rem SPDX-License-Identifier: MIT
rem Copyright (c) 2026 Marco Pistella
rem
rem build.bat - builds ADFDMSView.dll (Far Manager 3 plug-in) with the MSYS2 toolchains.
rem Run it from the Windows Command Prompt, in this folder.
rem
rem   build.bat         builds both versions
rem   build.bat x64     builds only the 64-bit version, into .\x64
rem   build.bat x86     builds only the 32-bit version, into .\x86
rem   build.bat noupx   (with or without x64/x86) skips UPX compression
rem   build.bat max     (with or without x64/x86) UPX also tries --ultra-brute: much slower
rem   build.bat zip     (with or without the others) creates ADFDMSView-<version>.zip; needs tar.exe
rem   Options can be combined (build.bat x64 max zip), except "max" with "noupx".
rem
rem MSYS2: if it is not found, the script only says where to download it (https://www.msys2.org) and
rem   asks you to install it and to run the script again. It never downloads or installs MSYS2.
rem Toolchains: x64 uses CLANG64 (default), or MINGW64 / UCRT64 when ENV64 selects them; x86 uses
rem   MINGW32. The script never installs a toolchain: if the one it needs is missing, it prints the
rem   pacman command that installs it, and that build stops.
rem CPU: the x64 DLL is built for the generic x86-64 CPU (-march=x86-64), so it runs on any 64-bit CPU.
rem   The x86 DLL is built for the i386 CPU with an FPU (-march=i386 -mfpmath=387): the floating point
rem   is x87 code that is never emulated, so the DLL needs an FPU. The MinGW runtime is built by MSYS2 for a
rem   newer CPU, so the x86 DLL also links i386compat.c, which replaces its only helper that has a CMOV.
rem Far SDK: plugin.hpp is searched in this folder, FARSDK, .\PluginSDK and the PluginSDK\Headers.c
rem   folder of an installed Far; if not found, it can be downloaded from the official repository.
rem Version: Info->Version in adfdmsview.c must agree with VER_MAJOR, VER_MINOR, VER_PATCH and
rem   VER_BUILD in adfdmsview.rc, and VER_STRING must be consistent with them.
rem UPX: the DLLs are packed with --best --lzma (--ultra-brute too with "max"). If UPX is missing,
rem   it is installed with pacman if possible; otherwise the DLL stays unpacked.
rem
rem Optional environment variables:
rem   MSYS2_ROOT   MSYS2 folder (default C:\msys64; prefer a short ASCII path without spaces)
rem   ENV64        x64 environments to try, in order: clang64, mingw64, ucrt64 (default: clang64 only)
rem   ENV32        x86 environments to try, in order (default: mingw32, the only one)
rem   FARSDK       folder containing plugin.hpp, or its Headers.c subfolder
rem   UPX_EXE      full path to upx.exe (otherwise PATH and MSYS2 folders are searched)
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0"
if errorlevel 1 (
  echo ERROR: cannot change to the folder of build.bat.
  exit /b 1
)

rem Use the folder of this script, not the caller's current directory. pushd also handles UNC paths.
set "HERE=%CD%\"
set "SRC=%HERE%adfdmsview.c"
set "RCFILE=%HERE%adfdmsview.rc"
set "SHIM32=%HERE%i386compat.c"
set "OUTNAME=ADFDMSView.dll"
set "OBJDIR=_ADFDMSView_build"
set "SDK="
set "MSYS="
set "UPX="

rem ---- command line ----
set "DO64="
set "DO32="
set "USEUPX=1"
set "UPXMAX="
set "DOZIP="
:args
if "%~1"=="" goto args_done
if /i "%~1"=="x64" (
  set "DO64=1"
) else if /i "%~1"=="x86" (
  set "DO32=1"
) else if /i "%~1"=="noupx" (
  set "USEUPX=0"
) else if /i "%~1"=="max" (
  set "UPXMAX=1"
) else if /i "%~1"=="zip" (
  set "DOZIP=1"
) else (
  echo ERROR: unknown option "%~1".
  goto usage
)
shift
goto args
:args_done
if "%USEUPX%"=="0" if defined UPXMAX (
  echo ERROR: "max" and "noupx" cannot be used together.
  goto usage
)
if not defined DO64 if not defined DO32 (
  set "DO64=1"
  set "DO32=1"
)
if not defined ENV64 set "ENV64=clang64"
if not defined ENV32 set "ENV32=mingw32"

rem ---- source files and distribution files ----
if not exist "%SRC%" (
  echo ERROR: source file "%SRC%" not found.
  goto fail
)
if not exist "%RCFILE%" (
  echo ERROR: resource file "%RCFILE%" not found.
  goto fail
)
if defined DO32 if not exist "%SHIM32%" (
  echo ERROR: file "%SHIM32%" not found; the 32-bit DLL needs it.
  goto fail
)
if not exist "ADFDMSViewEng.lng" (
  echo ERROR: language file ADFDMSViewEng.lng not found.
  goto fail
)
if defined DOZIP for %%F in (ADFDMSView.txt CHANGELOG.txt) do if not exist "%%F" echo ERROR: %%F is needed by the zip option.& goto fail
if defined DOZIP (
  where.exe tar.exe >nul 2>&1
  if errorlevel 1 (
    echo ERROR: tar.exe was not found; the zip option needs Windows 10 or later with tar.exe in PATH.
    goto fail
  )
)
set "LICFILE="
if exist "LICENSE" set "LICFILE=LICENSE"
if not defined LICFILE if exist "LICENSE.TXT" set "LICFILE=LICENSE.TXT"
if defined DOZIP if not defined LICFILE (
  echo ERROR: file LICENSE or LICENSE.TXT not found; it is needed by the zip option.
  goto fail
)

echo Source: %SRC%

rem ---- version: source and resource must agree ----
call :checkver
if errorlevel 1 goto fail

rem ---- Far Manager SDK header ----
call :findsdk
if errorlevel 1 goto fail

echo Far SDK: %SDK%

rem ---- MSYS2 folder ----
if defined MSYS2_ROOT if exist "%MSYS2_ROOT%\usr\bin\bash.exe" set "MSYS=%MSYS2_ROOT%"
if not defined MSYS if exist "C:\msys64\usr\bin\bash.exe" set "MSYS=C:\msys64"
if not defined MSYS if exist "C:\msys2\usr\bin\bash.exe" set "MSYS=C:\msys2"
for %%D in (C D E F G) do if not defined MSYS if exist "%%D:\msys64\usr\bin\bash.exe" set "MSYS=%%D:\msys64"
if not defined MSYS (
  for /f "tokens=2,*" %%A in ('reg query "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\MSYS2 64bit" /v InstallLocation 2^>nul ^| %SystemRoot%\System32\find.exe "InstallLocation"') do (
    if exist "%%B\usr\bin\bash.exe" set "MSYS=%%B"
  )
)
if not defined MSYS call :msysmissing
if not defined MSYS goto fail
set "MSYS2_ROOT=%MSYS%"
echo MSYS2: %MSYS%

rem ---- UPX ----
if "%USEUPX%"=="1" call :findupx
if "%USEUPX%"=="1" if defined UPXEXE echo UPX: %UPXEXE%
if "%USEUPX%"=="1" if not defined UPXEXE echo UPX not available: the DLLs will be left unpacked.

rem ---- compiler and linker flags (kept separate because they contain commas) ----
rem No -fdata-sections: it enlarges the zero-filled tables.
set "CFLAGS=-Os -fno-ident -fno-unwind-tables -fno-asynchronous-unwind-tables -fomit-frame-pointer -ffunction-sections -D__USE_MINGW_ANSI_STDIO=0 -DNDEBUG -Wall -Wno-unused-function"
set "LFLAGS=-shared -s -static-libgcc -nostartfiles -Wl,--gc-sections -Wl,--build-id=none -Wl,--no-insert-timestamp -Wl,--file-alignment,512"
rem CPU of the generated code: x64 any x86-64 CPU; x86 the i386 CPU with an FPU (x87, never emulated).
set "CPU64=-march=x86-64 -mtune=generic"
set "CPU32=-march=i386 -mtune=generic -mfpmath=387"

rem ---- builds ----
rem Call each build routine as a single IF command, never from a parenthesized IF block:
rem the routine uses labels and must return to the exact CALL site before the next
rem architecture starts.
set "FAILED="
if defined DO64 call :build x64 "%ENV64%" x64
if defined DO64 if errorlevel 1 set "FAILED=1"
if defined DO32 call :build x86 "%ENV32%" x86
if defined DO32 if errorlevel 1 set "FAILED=1"
rem Remove only our own temporary files; never recursively delete a possibly pre-existing folder.
for %%F in (res_x64.o res_x86.o ADFDMSView_x64.unpacked ADFDMSView_x86.unpacked) do if exist "%OBJDIR%\%%F" del /q "%OBJDIR%\%%F"
if exist "%OBJDIR%" rd "%OBJDIR%" 2>nul
if defined FAILED goto fail
if defined DOZIP call :mkzip
if defined DOZIP if errorlevel 1 goto fail

echo.
echo Build finished.
popd
exit /b 0

:usage
echo.
echo Usage: build.bat [x64] [x86] [noupx] [max] [zip]
echo   no option  builds both versions
echo   x64        builds only the 64-bit DLL into .\x64
echo   x86        builds only the 32-bit DLL into .\x86
echo   noupx      builds without UPX compression
echo   max        also asks UPX to try --ultra-brute ^(not with noupx^)
echo   zip        creates ADFDMSView-^<version^>.zip ^(needs tar.exe, Windows 10 or later^)
popd
exit /b 1

:fail
echo.
echo Build failed.
popd
exit /b 1

rem :findsdk - finds plugin.hpp in the project, FARSDK, or an installed Far; downloads it if needed
:findsdk
if exist "%HERE%plugin.hpp" (
  set "SDK=."
  exit /b 0
)

rem When FARSDK is explicitly set, use only that location (and its Headers.c subfolder).
if defined FARSDK set "SDK=%FARSDK%"
if defined FARSDK if not exist "%SDK%\plugin.hpp" if exist "%SDK%\Headers.c\plugin.hpp" set "SDK=%SDK%\Headers.c"
if defined FARSDK if exist "%SDK%\plugin.hpp" exit /b 0
if defined FARSDK echo ERROR: plugin.hpp not found in FARSDK="%FARSDK%" or its Headers.c subfolder.& goto sdk_failed

rem Default local SDK folder, then the usual installation folders of Far Manager.
set "SDK=PluginSDK"
if not exist "%SDK%\plugin.hpp" if exist "%SDK%\Headers.c\plugin.hpp" set "SDK=%SDK%\Headers.c"
if exist "%SDK%\plugin.hpp" exit /b 0
set "SDKFOUND="
for %%D in ("%ProgramFiles%" "%ProgramW6432%" "%ProgramFiles(x86)%") do (
  if not defined SDKFOUND if exist "%%~D\Far Manager\PluginSDK\Headers.c\plugin.hpp" (
    set "SDK=%%~D\Far Manager\PluginSDK\Headers.c"
    set "SDKFOUND=1"
  )
)
if defined SDKFOUND exit /b 0

rem The official header can be cached in .\PluginSDK for later builds.
set "SDK=%HERE%PluginSDK"
if not exist "%SDK%" mkdir "%SDK%"
if not exist "%SDK%" (
  echo ERROR: cannot create "%SDK%".
  goto sdk_failed
)
where curl.exe >nul 2>&1
if errorlevel 1 (
  echo plugin.hpp was not found and curl.exe is not available for downloading it.
  goto sdk_failed
)
echo plugin.hpp not found: downloading it from the official Far Manager repository ...
curl.exe -fsSL -o "%SDK%\plugin.hpp" https://raw.githubusercontent.com/FarGroup/FarManager/master/plugins/common/unicode/plugin.hpp
if errorlevel 1 del /q "%SDK%\plugin.hpp" 2>nul& goto sdk_download_failed
%SystemRoot%\System32\findstr.exe /c:"FARMANAGERVERSION_MAJOR" "%SDK%\plugin.hpp" >nul
if errorlevel 1 del /q "%SDK%\plugin.hpp" 2>nul& goto sdk_download_failed
echo Far SDK header downloaded into %SDK%.
exit /b 0

:sdk_download_failed
echo ERROR: plugin.hpp could not be downloaded or did not pass the header check.
:sdk_failed
echo        Copy Far's plugin.hpp into .\PluginSDK, set FARSDK to its folder,
echo        or install Far Manager with its PluginSDK\Headers.c folder.
exit /b 1

rem :msysmissing - MSYS2 was not found: says where to download it (nothing is downloaded or installed)
:msysmissing
echo.
echo ERROR: MSYS2 was not found. It provides the compilers used to build the DLLs.
echo        Download it from the official website https://www.msys2.org and install it
echo        ^(the default folder is C:\msys64^), then run build.bat again.
if defined MSYS2_ROOT echo        MSYS2_ROOT is set to "%MSYS2_ROOT%" but there is no usr\bin\bash.exe in it.
echo        If MSYS2 is installed in another folder, set MSYS2_ROOT to that folder.
exit /b 1

rem :build <arch> <environments to try> <output folder>
rem Keep this routine linear: it is called outside parenthesized IF blocks and returns with EXIT /B.
:build
setlocal
set "B_ARCH=%~1"
set "B_ENVS=%~2"
set "B_OUT=%~3"
set "B_BIN="
set "B_ENV="
set "B_CC="
for %%E in (%B_ENVS%) do call :probe %%E
if not defined B_BIN call :howto
if not defined B_BIN goto build_failed

set "PATH=%B_BIN%;%MSYS%\usr\bin;%PATH%"
echo.
echo ==== Building %B_ARCH% with %B_ENV% ====
echo Compiler folder: %B_BIN%
if /i "%B_ENV%"=="clang64" echo Runtime: UCRT ^(CLANG64^)
if /i "%B_ENV%"=="ucrt64" echo Runtime: UCRT ^(UCRT64^)
if /i "%B_ENV%"=="mingw64" echo Runtime: MSVCRT ^(MINGW64^)
if /i "%B_ENV%"=="mingw32" echo Runtime: MSVCRT ^(MINGW32^)

if not exist "%OBJDIR%" mkdir "%OBJDIR%"
if not exist "%OBJDIR%" echo [%B_ARCH%] ERROR: cannot create the temporary build folder "%OBJDIR%".& goto build_failed
if not exist "%B_OUT%" mkdir "%B_OUT%"
if not exist "%B_OUT%" echo [%B_ARCH%] ERROR: cannot create output folder "%B_OUT%".& goto build_failed
if exist "%B_OUT%\%OUTNAME%" del /q "%B_OUT%\%OUTNAME%"
if exist "%B_OUT%\%OUTNAME%" echo [%B_ARCH%] ERROR: cannot remove the previous DLL "%B_OUT%\%OUTNAME%".& goto build_failed

rem Compile the Windows version resource and link it into the DLL.
echo [%B_ARCH%] Compiling version resource ...
"%B_BIN%\windres.exe" -I"%SDK%" -O coff -i "%RCFILE%" -o "%OBJDIR%\res_%B_ARCH%.o"
if errorlevel 1 echo [%B_ARCH%] ERROR: resource compilation failed.& goto build_failed

rem CPU: see the header. GNU ld gets --exclude-libs so that the static libraries add no exports. CLANG64 links with
rem lld, which does not know that option and keeps those libraries out of the exports by itself; it gets
rem --export-all-symbols, so that it exports the entry points of the plug-in in every case.
set "B_CPU=%CPU64%"
if /i "%B_ARCH%"=="x86" set "B_CPU=%CPU32%"
set "B_LD=-Wl,--exclude-libs,ALL"
if /i "%B_ENV%"=="clang64" set "B_LD=-fuse-ld=lld -Wl,--export-all-symbols"
set "B_EXTRA=-Wl,-e,DllMain"
if /i "%B_ARCH%"=="x86" set "B_EXTRA=-Wl,--kill-at -Wl,-e,_DllMain@12"
rem x86 only: i386compat.c defines _vscprintf, so that the helper of the MinGW runtime, which has a CMOV, is not linked.
rem The function is not an entry point of the plug-in: it is kept out of the exports of the DLL.
set "B_SHIM="
if /i "%B_ARCH%"=="x86" set B_SHIM="%SHIM32%"
if /i "%B_ARCH%"=="x86" set "B_LD=%B_LD% -Wl,--exclude-symbols,_vscprintf"
echo [%B_ARCH%] Compiling and linking with %B_ENV% ^(%B_CC%^) ...
"%B_BIN%\%B_CC%" %CFLAGS% %B_CPU% -I"%SDK%" %LFLAGS% %B_LD% %B_EXTRA% -o "%B_OUT%\%OUTNAME%" "%SRC%" %B_SHIM% "%OBJDIR%\res_%B_ARCH%.o"
set "B_RC=%ERRORLEVEL%"
if exist "%OBJDIR%\res_%B_ARCH%.o" del /q "%OBJDIR%\res_%B_ARCH%.o"
if not "%B_RC%"=="0" echo [%B_ARCH%] ERROR: compilation or linking failed ^(exit code %B_RC%^).& del /q "%B_OUT%\%OUTNAME%" 2>nul& goto build_failed

echo [%B_ARCH%] Checking Far exports ...
call :chkexp
if errorlevel 1 del /q "%B_OUT%\%OUTNAME%" 2>nul& goto build_failed

rem Pack the DLL, if UPX is available. Preserve the plain DLL if UPX fails.
if "%USEUPX%"=="0" goto copy_languages
if not defined UPXEXE echo [%B_ARCH%] Note: UPX is not available; the DLL is left unpacked.& goto copy_languages
set "UPXOPT=--best --lzma"
if defined UPXMAX set "UPXOPT=--best --ultra-brute --lzma"
for %%F in ("%B_OUT%\%OUTNAME%") do set "SIZE0=%%~zF"
set "B_BACKUP=%OBJDIR%\ADFDMSView_%B_ARCH%.unpacked"
copy /b /y "%B_OUT%\%OUTNAME%" "%B_BACKUP%" >nul
if errorlevel 1 echo [%B_ARCH%] Warning: cannot make a backup; UPX is skipped and the DLL stays unpacked.& goto copy_languages
if defined UPXMAX echo [%B_ARCH%] UPX --ultra-brute can take a long time ...
echo [%B_ARCH%] Packing with UPX (%UPXOPT%) ...
"%UPXEXE%" %UPXOPT% -q "%B_OUT%\%OUTNAME%"
if errorlevel 1 goto upx_failed
for %%F in ("%B_OUT%\%OUTNAME%") do echo [%B_ARCH%] UPX: %SIZE0% bytes before, %%~zF bytes after.
del /q "%B_BACKUP%" 2>nul
goto copy_languages

:upx_failed
copy /b /y "%B_BACKUP%" "%B_OUT%\%OUTNAME%" >nul
if errorlevel 1 del /q "%B_OUT%\%OUTNAME%" "%B_BACKUP%" 2>nul& echo [%B_ARCH%] ERROR: UPX failed and the unpacked DLL could not be restored.& goto build_failed
del /q "%B_BACKUP%" 2>nul
echo [%B_ARCH%] Warning: UPX failed; the unpacked DLL has been restored.

:copy_languages
copy /y "ADFDMSView*.lng" "%B_OUT%\" >nul
if errorlevel 1 echo [%B_ARCH%] ERROR: could not copy ADFDMSView language files into "%B_OUT%".& goto build_failed
for %%F in ("%B_OUT%\%OUTNAME%") do echo [%B_ARCH%] Built: %%~fF - %%~zF bytes
endlocal
exit /b 0

:build_failed
if exist "%OBJDIR%\res_%B_ARCH%.o" del /q "%OBJDIR%\res_%B_ARCH%.o"
endlocal
exit /b 1

rem :probe <environment> - selects the first environment that has the compiler and windres.exe
rem   (clang.exe in CLANG64; gcc.exe in MINGW64, UCRT64 and MINGW32)
:probe
if defined B_BIN exit /b 0
set "P_CC="
if /i "%B_ARCH%"=="x64" if /i "%~1"=="clang64" set "P_CC=clang.exe"
if /i "%B_ARCH%"=="x64" if /i "%~1"=="mingw64" set "P_CC=gcc.exe"
if /i "%B_ARCH%"=="x64" if /i "%~1"=="ucrt64" set "P_CC=gcc.exe"
if /i "%B_ARCH%"=="x86" if /i "%~1"=="mingw32" set "P_CC=gcc.exe"
if not defined P_CC exit /b 0
if exist "%MSYS%\%~1\bin\%P_CC%" if exist "%MSYS%\%~1\bin\windres.exe" (
  set "B_BIN=%MSYS%\%~1\bin"
  set "B_ENV=%~1"
  set "B_CC=%P_CC%"
)
exit /b 0

rem :howto - no usable toolchain was found: prints the pacman command that installs it (nothing is installed)
:howto
echo.
if /i "%B_ARCH%"=="x86" goto howto_x86
echo [%B_ARCH%] ERROR: no x64 toolchain was found ^(tried: %B_ENVS%^).
echo [%B_ARCH%] A toolchain is usable when its compiler ^(clang.exe, or gcc.exe for MINGW64 and UCRT64^) and
echo [%B_ARCH%] windres.exe are installed. This script does not install toolchains: open an MSYS2 shell
echo [%B_ARCH%] ^(any MSYS2 window from the Start menu^), install the one you need, then run build.bat again.
echo.
echo             CLANG64 ^(default^)   pacman -S --needed mingw-w64-clang-x86_64-toolchain
echo             MINGW64              pacman -S --needed mingw-w64-x86_64-toolchain
echo             UCRT64               pacman -S --needed mingw-w64-ucrt-x86_64-toolchain
echo.
echo [%B_ARCH%] CLANG64 is used unless ENV64 says otherwise: set "ENV64=mingw64" or set "ENV64=ucrt64".
echo [%B_ARCH%] If pacman reports problems, update MSYS2 first with: pacman -Syu ^(repeat it until nothing is left^).
exit /b 1

:howto_x86
echo [%B_ARCH%] ERROR: the x86 toolchain was not found ^(tried: %B_ENVS%^).
echo [%B_ARCH%] It is usable when gcc.exe and windres.exe are installed. This script does not install
echo [%B_ARCH%] toolchains: open an MSYS2 shell ^(any MSYS2 window from the Start menu^), install it,
echo [%B_ARCH%] then run build.bat again.
echo.
echo             MINGW32              pacman -S --needed mingw-w64-i686-toolchain
echo.
echo [%B_ARCH%] If pacman reports problems, update MSYS2 first with: pacman -Syu ^(repeat it until nothing is left^).
exit /b 1

rem :findupx - searches PATH/MSYS2 and installs UPX with pacman if it is not found
:findupx
set "UPXEXE="
if defined UPX_EXE if exist "%UPX_EXE%" set "UPXEXE=%UPX_EXE%"
if not defined UPXEXE for /f "delims=" %%U in ('where.exe upx.exe 2^>nul') do if not defined UPXEXE set "UPXEXE=%%U"
for %%P in ("%MSYS%\mingw64\bin" "%MSYS%\mingw32\bin" "%MSYS%\ucrt64\bin" "%MSYS%\clang64\bin" "%MSYS%\usr\bin") do (
  if not defined UPXEXE if exist "%%~P\upx.exe" set "UPXEXE=%%~P\upx.exe"
)
if defined UPXEXE exit /b 0

rem Prefer a native MinGW UPX executable: it runs directly from cmd.exe and accepts Windows paths.
set "UPXPKG=mingw-w64-x86_64-upx"
echo UPX was not found; trying to install the MINGW64 package %UPXPKG% with pacman ...
"%MSYS%\usr\bin\bash.exe" -lc "pacman -S --needed --noconfirm %UPXPKG%"
if exist "%MSYS%\mingw64\bin\upx.exe" set "UPXEXE=%MSYS%\mingw64\bin\upx.exe"
if not defined UPXEXE if exist "%MSYS%\ucrt64\bin\upx.exe" set "UPXEXE=%MSYS%\ucrt64\bin\upx.exe"
if not defined UPXEXE echo Warning: UPX could not be installed; the DLLs will be built unpacked.
exit /b 0

rem :checkver - source Info->Version and resource version must agree
:checkver
rem In FOR /F command strings, leave find.exe unquoted: cmd /c otherwise misparses the command line.
set "CV="
for /f "tokens=1,4-7 delims=(), " %%a in ('%SystemRoot%\System32\find.exe "Info->Version" "%SRC%"') do (
  if "%%a"=="Info->Version" set "CV=%%b.%%c.%%d.%%e"
)
if not defined CV (
  echo ERROR: Info-^>Version was not found in %SRC%.
  exit /b 1
)
for %%V in (MAJOR MINOR PATCH BUILD) do (
  for /f "tokens=2,3" %%A in ('%SystemRoot%\System32\find.exe "#define VER_%%V " "%RCFILE%"') do (
    if "%%A"=="VER_%%V" set "RV_%%V=%%B"
  )
)
set "RCV=%RV_MAJOR%.%RV_MINOR%.%RV_PATCH%.%RV_BUILD%"
if not "%CV%"=="%RCV%" (
  echo ERROR: version mismatch: %SRC% has %CV%, %RCFILE% has %RCV%.
  exit /b 1
)
set "VERSTR=%RV_MAJOR%.%RV_MINOR%.%RV_PATCH%"
if not "%RV_BUILD%"=="0" set "VERSTR=%VERSTR%.%RV_BUILD%"
set "RS="
for /f "tokens=3" %%N in ('%SystemRoot%\System32\find.exe "#define VER_STRING " "%RCFILE%"') do set "RS=%%~N"
if not "%RS%"=="%VERSTR%" (
  echo ERROR: VER_STRING in %RCFILE% is "%RS%", expected "%VERSTR%".
  exit /b 1
)
echo Version: %VERSTR%
exit /b 0

rem :chkexp - verifies all Far plug-in entry points are exported with their expected names
:chkexp
if not exist "%B_BIN%\objdump.exe" (
  echo [%B_ARCH%] Warning: objdump.exe not found; export check skipped.
  exit /b 0
)
rem Keep the FOR body as a CALL to a separate routine. An unescaped parenthesis in an
rem diagnostic inside nested FOR/IF blocks can terminate a CMD block while it is parsed.
set "CHKEXP_FAILED="
for %%X in (GetGlobalInfoW SetStartupInfoW GetPluginInfoW AnalyseW OpenW GetOpenPanelInfoW GetFindDataW FreeFindDataW ClosePanelW SetDirectoryW GetFilesW PutFilesW DeleteFilesW MakeDirectoryW) do call :chkexp_one %%X
if defined CHKEXP_FAILED exit /b 1
exit /b 0

:chkexp_one
if /i "%B_ENV%"=="clang64" goto chkexp_llvm
"%B_BIN%\objdump.exe" -p "%B_OUT%\%OUTNAME%" | %SystemRoot%\System32\findstr.exe /r /c:"[^A-Za-z0-9_@]%~1$" >nul
goto chkexp_done
:chkexp_llvm
rem The objdump of CLANG64 is llvm-objdump: its lines do not end with CR LF, so the end-of-line anchor above
rem cannot be relied on. Look for the name after a space instead: both kinds of objdump print it that way.
"%B_BIN%\objdump.exe" -p "%B_OUT%\%OUTNAME%" | %SystemRoot%\System32\find.exe " %~1" >nul
:chkexp_done
if errorlevel 1 (
  echo [%B_ARCH%] ERROR: export %~1 not found in %B_OUT%\%OUTNAME% - check the linker export options.
  set "CHKEXP_FAILED=1"
)
exit /b 0

rem :mkzip - creates ADFDMSView-<version>.zip with the built DLL folders and documentation
:mkzip
setlocal
set "ZIPLIST=ADFDMSView.txt CHANGELOG.txt %LICFILE%"
if defined DO64 set "ZIPLIST=%ZIPLIST% x64"
if defined DO32 set "ZIPLIST=%ZIPLIST% x86"
set "ZIPFILE=ADFDMSView-%VERSTR%.zip"
if exist "%ZIPFILE%" del /q "%ZIPFILE%"
tar.exe -a -c -f "%ZIPFILE%" %ZIPLIST%
if errorlevel 1 (
  echo ERROR: tar.exe could not create %ZIPFILE%.
  endlocal
  exit /b 1
)
for %%F in ("%ZIPFILE%") do echo Package: %%~fF - %%~zF bytes
endlocal
exit /b 0
