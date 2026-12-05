@echo off
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul 2>&1

:: ============================================================================
:: PluribusDB & NavMesh Interactive Menu Launcher (Windows)
:: Double-click update_pluribus.bat to open the menu.
:: Automatically detects if any Python generator script OR WoW/Wago/SavedVars
:: data changed and rebuilds everything needed.
:: ============================================================================

set "TOOLS_DIR=%~dp0"
if "%TOOLS_DIR:~-1%"=="\" set "TOOLS_DIR=%TOOLS_DIR:~0,-1%"
for %%I in ("%TOOLS_DIR%\..") do set "REPO_ROOT=%%~fI"

set "IN_REPO=0"
if exist "%REPO_ROOT%\PluribusCore\PluribusCore.toc" set "IN_REPO=1"

:: Find working Python 3 executable (prefer py -3 / standard python)
set "PY_CMD="
where py >nul 2>&1
if not errorlevel 1 (
    py -3 -c "import sys; assert sys.version_info >= (3, 8)" >nul 2>&1
    if not errorlevel 1 set "PY_CMD=py -3"
)
if not defined PY_CMD (
    where python >nul 2>&1
    if not errorlevel 1 (
        python -c "import sys; assert sys.version_info >= (3, 8)" >nul 2>&1
        if not errorlevel 1 set "PY_CMD=python"
    )
)
if not defined PY_CMD (
    where python3 >nul 2>&1
    if not errorlevel 1 (
        python3 -c "import sys; assert sys.version_info >= (3, 8)" >nul 2>&1
        if not errorlevel 1 set "PY_CMD=python3"
    )
)
if not defined PY_CMD (
    echo [ERROR] Python 3.8+ was not found! Please install Python 3 and add it to PATH.
    pause
    exit /b 1
)

:: Internal unattended entry point used ONLY by Windows Task Scheduler
if /I "%~1"=="__scheduled_auto" (
    set "SCHEDULED=1"
    set "FORCE_REBUILD=0"
    set "DO_PULL=0"
    set "DO_PUSH=0"
    set "SUB_MODE="
    if /I "%~2"=="push" (
        set "DO_PULL=1"
        set "DO_PUSH=1"
    )
    goto :execute_build
)

set "SCHEDULED=0"

:main_menu
cls
echo ========================================================================
echo   PluribusDB ^& NavMesh Builder  (Warcraft Forever 1.60.1)
echo ========================================================================
echo   Python : !PY_CMD!
if "%IN_REPO%"=="1" (
    echo   Mode   : Git Repository ^(!REPO_ROOT!^)
) else (
    echo   Mode   : Standalone Folder ^(!TOOLS_DIR!^)
)
echo ------------------------------------------------------------------------
echo   [1] Smart Auto-Update
echo       Checks scripts ^& data; rebuilds EVERYTHING if any script changed,
echo       or updates only changed data (DB2, NavMesh, GearSim, Guides, DBM)
echo.
echo   [2] Force Full Rebuild Everything
echo       Rebuilds ALL data from scratch regardless of cache (--refresh)
echo.
echo   [3] Rebuild Single Component...
echo       (NavMesh only / GearSim only / Leveling Guides only / DBM only)
echo.
if "%IN_REPO%"=="1" (
    echo   [4] Git Pull + Smart Auto-Update + Push to main ^(CurseForge Beta^)
    echo   [5] Git Pull + Force Full Rebuild + Push to main ^(CurseForge Beta^)
    echo.
)
echo   [6] Automatic Schedule (Windows Task Scheduler)...
echo   [0] Exit
echo ========================================================================
if "%IN_REPO%"=="1" (
    choice /C 1234560 /N /M "Select an option [1-6, 0 to Exit]: "
    set "SEL=!ERRORLEVEL!"
    if "!SEL!"=="7" exit /b 0
    if "!SEL!"=="1" (set "FORCE_REBUILD=0" & set "DO_PULL=0" & set "DO_PUSH=0" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="2" (set "FORCE_REBUILD=1" & set "DO_PULL=0" & set "DO_PUSH=0" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="3" goto :component_menu
    if "!SEL!"=="4" (set "FORCE_REBUILD=0" & set "DO_PULL=1" & set "DO_PUSH=1" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="5" (set "FORCE_REBUILD=1" & set "DO_PULL=1" & set "DO_PUSH=1" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="6" goto :scheduler_menu
) else (
    choice /C 12360 /N /M "Select an option [1-3, 6, 0 to Exit]: "
    set "SEL=!ERRORLEVEL!"
    if "!SEL!"=="5" exit /b 0
    if "!SEL!"=="1" (set "FORCE_REBUILD=0" & set "DO_PULL=0" & set "DO_PUSH=0" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="2" (set "FORCE_REBUILD=1" & set "DO_PULL=0" & set "DO_PUSH=0" & set "SUB_MODE=" & goto :execute_build)
    if "!SEL!"=="3" goto :component_menu
    if "!SEL!"=="4" goto :scheduler_menu
)
goto :main_menu

:component_menu
cls
echo ========================================================================
echo   Rebuild Single Component
echo ========================================================================
echo   [1] NavMesh only (force rebuild from WoW Forever map files)
echo   [2] GearSim Rankings only (force rebuild)
echo   [3] Leveling Guides only (rebuild)
echo   [4] DBM Abilities only (rebuild)
echo   [0] Back to Main Menu
echo ========================================================================
choice /C 12340 /N /M "Select component [1-4, 0 to Back]: "
set "CSEL=!ERRORLEVEL!"
if "!CSEL!"=="5" goto :main_menu
set "DO_PULL=0"
set "DO_PUSH=0"
set "FORCE_REBUILD=1"
if "!CSEL!"=="1" set "SUB_MODE=--nav-only"
if "!CSEL!"=="2" set "SUB_MODE=--sim-only"
if "!CSEL!"=="3" set "SUB_MODE=--guides-only"
if "!CSEL!"=="4" set "SUB_MODE=--dbm-only"
goto :execute_build

:scheduler_menu
cls
set "TASK_NAME=PluribusDB_AutoUpdate"
set "SELF_PATH=%~f0"
echo ========================================================================
echo   Windows Task Scheduler (Automatic Background Updates)
echo ========================================================================
echo   Task Name: !TASK_NAME!
echo ------------------------------------------------------------------------
echo   [1] Install daily auto-update at 18:00 (Smart Auto-Update locally)
if "%IN_REPO%"=="1" (
    echo   [2] Install daily auto-update at 18:00 ^(Smart Auto-Update + Git Push^)
)
echo   [3] Check current task status
echo   [4] Remove scheduled task
echo   [0] Back to Main Menu
echo ========================================================================
if "%IN_REPO%"=="1" (
    choice /C 12340 /N /M "Select option [1-4, 0 to Back]: "
    set "SSEL=!ERRORLEVEL!"
    if "!SSEL!"=="5" goto :main_menu
    if "!SSEL!"=="1" (
        echo.
        schtasks /Create /TN "!TASK_NAME!" /TR "\"!SELF_PATH!\" __scheduled_auto" /SC DAILY /ST 18:00 /F
        pause
        goto :scheduler_menu
    )
    if "!SSEL!"=="2" (
        echo.
        schtasks /Create /TN "!TASK_NAME!" /TR "\"!SELF_PATH!\" __scheduled_auto push" /SC DAILY /ST 18:00 /F
        pause
        goto :scheduler_menu
    )
    if "!SSEL!"=="3" (
        echo.
        schtasks /Query /TN "!TASK_NAME!" /FO LIST
        pause
        goto :scheduler_menu
    )
    if "!SSEL!"=="4" (
        echo.
        schtasks /Delete /TN "!TASK_NAME!" /F
        pause
        goto :scheduler_menu
    )
) else (
    choice /C 1340 /N /M "Select option [1, 3, 4, 0 to Back]: "
    set "SSEL=!ERRORLEVEL!"
    if "!SSEL!"=="4" goto :main_menu
    if "!SSEL!"=="1" (
        echo.
        schtasks /Create /TN "!TASK_NAME!" /TR "\"!SELF_PATH!\" __scheduled_auto" /SC DAILY /ST 18:00 /F
        pause
        goto :scheduler_menu
    )
    if "!SSEL!"=="2" (
        echo.
        schtasks /Query /TN "!TASK_NAME!" /FO LIST
        pause
        goto :scheduler_menu
    )
    if "!SSEL!"=="3" (
        echo.
        schtasks /Delete /TN "!TASK_NAME!" /F
        pause
        goto :scheduler_menu
    )
)
goto :scheduler_menu

:execute_build
echo.
if "%IN_REPO%"=="1" if "%DO_PULL%"=="1" (
    where git >nul 2>&1
    if not errorlevel 1 (
        echo [Git] Pulling latest generator scripts from origin/main...
        pushd "!REPO_ROOT!"
        git pull --rebase --autostash origin main
        popd
    )
)

set "PY_ARGS="
if defined SUB_MODE set "PY_ARGS=!PY_ARGS! !SUB_MODE!"
if "%FORCE_REBUILD%"=="1" (
    set "PY_ARGS=!PY_ARGS! --refresh"
    echo [Build] Full rebuild requested ^(--refresh^)...
) else (
    echo [Build] Checking script hashes ^& data changes ^(rebuilds everything automatically if scripts changed^)...
)

if "%IN_REPO%"=="1" (
    set "PY_ARGS=!PY_ARGS! --out "!REPO_ROOT!\PluribusDB" --nav-out "!REPO_ROOT!\PluribusNavigation\Data\ExtractedNavMesh.lua""
)

echo.
echo [Run] !PY_CMD! "!TOOLS_DIR!\update_pluribus.py" !PY_ARGS!
echo ------------------------------------------------------------------------
!PY_CMD! "!TOOLS_DIR!\update_pluribus.py" !PY_ARGS!
set "EXIT_CODE=!ERRORLEVEL!"

if not "!EXIT_CODE!"=="0" (
    echo.
    echo [ERROR] update_pluribus.py exited with code !EXIT_CODE!.
    if "%SCHEDULED%"=="1" exit /b !EXIT_CODE!
    pause
    goto :main_menu
)

if "%IN_REPO%"=="1" if "%DO_PUSH%"=="1" (
    if exist "!TOOLS_DIR!\push_local_db.py" (
        echo.
        echo [Git] Pushing updated PluribusDB / NavMesh files to origin/main...
        pushd "!REPO_ROOT!"
        !PY_CMD! "!TOOLS_DIR!\push_local_db.py"
        set "PUSH_CODE=!ERRORLEVEL!"
        popd
        if not "!PUSH_CODE!"=="0" (
            echo [WARNING] push_local_db.py exited with code !PUSH_CODE!.
            if "%SCHEDULED%"=="1" exit /b !PUSH_CODE!
            pause
            goto :main_menu
        )
    )
)

echo.
echo [Done] PluribusDB update completed successfully!
if "%SCHEDULED%"=="1" exit /b 0
echo.
pause
goto :main_menu
