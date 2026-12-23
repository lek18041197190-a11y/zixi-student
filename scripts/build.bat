@echo off
setlocal
rem ============================================================
rem Unified build script for zixi-student (single branch, all platforms)
rem Usage: scripts\build.bat android|windows|ohos|ohos-debug
rem
rem Dependency policy (guards against the leyi-gd 4.0.17+92 incident:
rem ohos overrides leaked into android/PC packages):
rem   android/ios/windows : pubspec.yaml standard hosted deps,
rem                         build with C:\dev\flutter
rem   ohos : temporarily mounts pubspec_overrides.yaml (copied from
rem          pubspec_overrides_ohos.yaml), builds with C:\dev\flutter_ohos,
rem          then restores overrides and pubspec.lock automatically.
rem iOS is built on macOS / Codemagic with standard deps (flutter build ios).
rem NOTE 1: every flutter.bat invocation MUST use "call", otherwise
rem         control transfers into flutter.bat and never returns.
rem NOTE 2: all script output is ASCII-only (PowerShell codepage traps).
rem ============================================================

set STD_FLUTTER=C:\dev\flutter\bin\flutter.bat
set OHOS_FLUTTER=C:\dev\flutter_ohos\bin\flutter.bat

if "%~1"=="" goto usage
set TARGET=%~1

if /i "%TARGET%"=="ohos" goto ohos
if /i "%TARGET%"=="ohos-debug" goto ohos-debug
if /i "%TARGET%"=="android" goto standard
if /i "%TARGET%"=="windows" goto standard
goto usage

:usage
echo Usage: scripts\build.bat android^|windows^|ohos^|ohos-debug
exit /b 1

:standard
rem ---- preflight 1: ohos overrides must NOT be mounted ----
if exist pubspec_overrides.yaml (
  echo [ERROR] pubspec_overrides.yaml is mounted - ohos overrides are active.
  echo         Android/iOS/Windows would be built with broken deps.
  echo         Delete it, run pub get with C:\dev\flutter, then rebuild.
  exit /b 1
)
rem ---- preflight 2: android flutter.sdk must point to standard flutter ----
findstr /C:"flutter_ohos" android\local.properties >nul 2>&1
if not errorlevel 1 (
  echo [ERROR] android\local.properties flutter.sdk points to flutter_ohos.
  echo         That produces an APK without MainActivity - instant crash.
  echo         Set it back to C:\dev\flutter first.
  exit /b 1
)
rem ---- preflight 3: kotlin jvmTarget must stay JVM_17 (leyi-gd commit e95485a:
rem      deleting it makes standard builds fall back to JVM 21 and conflict
rem      with Java 17) ----
findstr /C:"JVM_17" android\app\build.gradle.kts >nul 2>&1
if errorlevel 1 (
  echo [ERROR] android\app\build.gradle.kts lost "JvmTarget.JVM_17".
  echo         Restore kotlin compilerOptions jvmTarget = JVM_17 first.
  exit /b 1
)
call "%STD_FLUTTER%" pub get
if errorlevel 1 exit /b 1
if /i "%TARGET%"=="windows" (
  rem ---- purge stale plugin DLLs (leyi-gd commit c46960f: a harmony-era
  rem      connectivity_plus_plugin.dll returned String while Dart expected
  rem      List, livekit signal connect always failed; MSBuild reused the
  rem      stale DLL because the plugin symlink path did not change) ----
  if exist build\windows\x64\plugins rd /s /q build\windows\x64\plugins
)
if /i "%TARGET%"=="android" call "%STD_FLUTTER%" build apk --release
if /i "%TARGET%"=="windows" call "%STD_FLUTTER%" build windows --release
exit /b %errorlevel%

:ohos
call powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sync_ohos_version.ps1"
if errorlevel 1 exit /b 1
rem ---- ohos release build: mount overrides, build, restore ----
if not exist pubspec_overrides_ohos.yaml (
  echo [ERROR] pubspec_overrides_ohos.yaml not found
  exit /b 1
)
copy /y pubspec_overrides_ohos.yaml pubspec_overrides.yaml >nul
if exist pubspec.lock copy /y pubspec.lock pubspec.lock.harmony.bak >nul

call "%OHOS_FLUTTER%" pub get
set PUBGET_RC=%errorlevel%
if not "%PUBGET_RC%"=="0" goto ohos_cleanup

call "%OHOS_FLUTTER%" build hap --release
set OHOS_RC=%errorlevel%

:ohos_cleanup
if exist pubspec_overrides.yaml del pubspec_overrides.yaml
if exist pubspec.lock.harmony.bak move /y pubspec.lock.harmony.bak pubspec.lock >nul
echo [INFO] Restored pubspec_overrides.yaml and pubspec.lock. Standard builds are ready.
exit /b %OHOS_RC%

:ohos-debug
call powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sync_ohos_version.ps1"
if errorlevel 1 exit /b 1
rem ---- ohos DEBUG build: same mount/restore flow as :ohos, but builds a
rem      debug hap that contains the x86_64 flutter engine so it can install
rem      on x86_64 emulators. Do NOT ship debug haps - release hap is arm64. ----
if not exist pubspec_overrides_ohos.yaml (
  echo [ERROR] pubspec_overrides_ohos.yaml not found
  exit /b 1
)
copy /y pubspec_overrides_ohos.yaml pubspec_overrides.yaml >nul
if exist pubspec.lock copy /y pubspec.lock pubspec.lock.harmony.bak >nul

call "%OHOS_FLUTTER%" pub get
set PUBGET_RC=%errorlevel%
if not "%PUBGET_RC%"=="0" goto ohos_debug_cleanup

call "%OHOS_FLUTTER%" build hap --debug --target-platform ohos-x64
set OHOS_RC=%errorlevel%

:ohos_debug_cleanup
if exist pubspec_overrides.yaml del pubspec_overrides.yaml
if exist pubspec.lock.harmony.bak move /y pubspec.lock.harmony.bak pubspec.lock >nul
echo [INFO] Restored pubspec_overrides.yaml and pubspec.lock.
exit /b %OHOS_RC%
