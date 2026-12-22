@echo off
rem ===========================================================================
rem  update-data.cmd - refresh all transport data and ship it to master.
rem
rem    1. checks prerequisites: git, npm, GitHub CLI logged in, clean tree
rem    2. syncs master and creates branch  chore/DDMMYYYY-data
rem    3. runs  npm start -- --fresh   (errors go to logs\download-*.log)
rem    4. commits out\, pushes, opens a PR into master and merges it
rem
rem  Usage:  update-data.cmd              full run, merges the PR
rem          update-data.cmd --no-merge   stop after opening the PR
rem ===========================================================================
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0"

set "BASE=master"
set "NO_MERGE="
if /i "%~1"=="--no-merge" set "NO_MERGE=1"

rem Pause at the end when launched by double-click so the window stays open.
set "PAUSE_AT_END="
set "_cl=%cmdcmdline:"=%"
call set "_rest=%%_cl:%~f0=%%"
if not "%_rest%"=="%_cl%" set "PAUSE_AT_END=1"

rem Locale-independent timestamp, e.g. 22122026_215501
for /f %%a in ('powershell -NoProfile -Command "Get-Date -Format ddMMyyyy_HHmmss"') do set "STAMP=%%a"
if not defined STAMP (
  echo [script] ERROR: could not read the current date via PowerShell.
  goto :end_fail
)
set "D=%STAMP:~0,8%"
set "BRANCH=chore/%D%-data"
set "TITLE=chore/%D%-data"

if not exist logs mkdir logs
if not exist tmp mkdir tmp
set "LOG=%CD%\logs\download-%STAMP%.log"
set "LOG_ARG=logs/download-%STAMP%.log"
set "OUT=%CD%\tmp\update-data-%STAMP%.out"
set "BODY=%CD%\tmp\pr-body-%STAMP%.md"
set "GH_PROMPT_DISABLED=1"

call :log ===== update-data %STAMP% - branch %BRANCH% =====
call :log Log file: %LOG%

rem --- 1. Prerequisites ------------------------------------------------------
where git >nul 2>&1 || (set "ERR=git is not on PATH." & goto :die)
where npm >nul 2>&1 || (set "ERR=npm is not on PATH." & goto :die)

set "GH=gh"
where gh >nul 2>&1 || if exist "%ProgramFiles%\GitHub CLI\gh.exe" set "GH=%ProgramFiles%\GitHub CLI\gh.exe"
call "%GH%" --version >nul 2>&1
if not errorlevel 1 goto :gh_found
choice /c YN /m "GitHub CLI (gh) not found. Install it now with winget"
if errorlevel 2 (set "ERR=GitHub CLI is required. Install: winget install --id GitHub.cli -e" & goto :die)
winget install --id GitHub.cli -e --accept-source-agreements --accept-package-agreements
set "GH=%ProgramFiles%\GitHub CLI\gh.exe"
call "%GH%" --version >nul 2>&1 || (set "ERR=GitHub CLI install failed." & goto :die)
:gh_found

call "%GH%" auth status >nul 2>&1
if not errorlevel 1 goto :gh_authed
call :log GitHub CLI is not logged in - starting gh auth login...
call "%GH%" auth login --hostname github.com --git-protocol https --web
call "%GH%" auth status >nul 2>&1 || (set "ERR=GitHub CLI is not logged in. Run: gh auth login" & goto :die)
:gh_authed

set "DIRTY="
for /f "delims=" %%s in ('git status --porcelain') do set "DIRTY=1"
if defined DIRTY (set "ERR=Working tree has uncommitted changes. Commit or stash them first." & goto :die)

git show-ref --verify --quiet "refs/heads/%BRANCH%"
if not errorlevel 1 (set "ERR=Local branch %BRANCH% already exists. Delete it with: git branch -D %BRANCH%" & goto :die)
git ls-remote --exit-code --heads origin "%BRANCH%" >nul 2>&1
if not errorlevel 1 (set "ERR=Branch %BRANCH% already exists on origin." & goto :die)

rem --- 2. Sync master and create the branch ----------------------------------
call :log Syncing %BASE%...
call :run git checkout %BASE% || (set "ERR=git checkout %BASE% failed." & goto :die)
call :run git pull --ff-only origin %BASE% || (set "ERR=git pull failed." & goto :die)
call :run git checkout -b %BRANCH% || (set "ERR=Could not create branch %BRANCH%." & goto :die)

rem --- 3. Download ---------------------------------------------------------
call :log Downloading: npm start -- --fresh   - this can take a while
call npm start -- --fresh --log-file=%LOG_ARG%
set "RC=%errorlevel%"
if "%RC%"=="0" goto :download_ok
if not "%RC%"=="2" (set "ERR=Download crashed - exit code %RC%. See %LOG%. You are on %BRANCH% with the partial output." & goto :die)

echo.
call :log Some downloads FAILED - their previous data was kept:
findstr /l /c:"[run] FAILED " "%LOG%"
echo.
choice /c YN /m "Continue to commit, push and open the PR anyway"
if errorlevel 2 (set "ERR=Stopped after failed downloads. You are on %BRANCH% with the new output." & goto :die)
:download_ok

rem --- 4. Commit, push, PR, merge -------------------------------------------
call :run git add -A -- out || (set "ERR=git add failed." & goto :die)
git diff --cached --quiet
if errorlevel 1 goto :has_changes
call :log No data changes - nothing to commit. Cleaning up branch.
git checkout %BASE% >nul 2>&1
git branch -D %BRANCH% >nul 2>&1
goto :end_ok
:has_changes

call :run git commit -m "%TITLE%" || (set "ERR=git commit failed." & goto :die)

set "STRAY="
for /f "delims=" %%s in ('git status --porcelain') do set "STRAY=1"
if defined STRAY (
  call :log WARNING: files outside out\ changed and were NOT committed:
  git status --short
)

call :log Pushing %BRANCH%...
call :run git push -u origin %BRANCH% || (set "ERR=git push failed." & goto :die)

> "%BODY%" (
  echo Automated data refresh on %D:~0,2%/%D:~2,2%/%D:~4,4%.
  echo.
  echo - Command: `npm start -- --fresh`
  echo - Run log: `logs/download-%STAMP%.log` - local only, not committed
  echo.
  echo ### Download results
  echo.
  echo ```
  findstr /l /c:"[run] " "%LOG%"
  echo ```
)

call :log Creating PR into %BASE%...
call :run "%GH%" pr create --base %BASE% --head %BRANCH% --title "%TITLE%" --body-file "%BODY%" || (set "ERR=PR creation failed. Branch %BRANCH% is pushed - open the PR on GitHub." & goto :die)
set "PRURL="
for /f "usebackq delims=" %%u in ("%OUT%") do set "PRURL=%%u"
if not "%PRURL:~0,8%"=="https://" (set "ERR=Could not read the PR URL from gh output." & goto :die)
call :log PR: %PRURL%

if defined NO_MERGE (
  call :log --no-merge given - leaving the PR open.
  goto :end_ok
)

rem GitHub may still be computing mergeability right after creation - retry.
set /a TRY=0
:merge_retry
set /a TRY+=1
call :log Merging PR - attempt %TRY%/3...
call :run "%GH%" pr merge "%PRURL%" --merge --delete-branch
if not errorlevel 1 goto :merged
if %TRY% geq 3 (set "ERR=Merge failed. The PR is still open: %PRURL%" & goto :die)
ping -n 11 127.0.0.1 >nul
goto :merge_retry
:merged

call :run git checkout %BASE%
call :run git pull --ff-only origin %BASE%
git branch -D %BRANCH% >nul 2>&1
call :log Merged: %PRURL%
goto :end_ok

rem ===========================================================================
rem  Helpers
rem ===========================================================================

rem :log <message>  - print and append to the run log
:log
echo [script] %*
>>"%LOG%" echo %DATE% %TIME% [script] %*
exit /b 0

rem :run <command...>  - run a command, show its output, append it to the log,
rem                     and keep a copy in %OUT%; returns the command's exit code
:run
>>"%LOG%" echo %DATE% %TIME% [script] $ %*
call %* > "%OUT%" 2>&1
set "_rc=%errorlevel%"
type "%OUT%"
type "%OUT%" >> "%LOG%"
exit /b %_rc%

:die
call :log ERROR: %ERR%
:end_fail
if exist "%BODY%" del "%BODY%" >nul 2>&1
if exist "%OUT%" del "%OUT%" >nul 2>&1
if defined PAUSE_AT_END pause
exit /b 1

:end_ok
call :log Done.
if exist "%BODY%" del "%BODY%" >nul 2>&1
if exist "%OUT%" del "%OUT%" >nul 2>&1
if defined PAUSE_AT_END pause
exit /b 0
