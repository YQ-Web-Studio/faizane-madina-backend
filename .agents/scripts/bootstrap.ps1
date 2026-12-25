<#
.SYNOPSIS
    Idempotent Zero-to-Hero Windows bootstrap script for YQ Web Studio.

.DESCRIPTION
    Sets up everything a developer needs so an AI agent can ship any Jira ticket
    end-to-end (ticket -> code -> tests -> web/mobile screenshots -> PR -> Code Review):
    - Core CLIs (Git, Node 22 LTS, GitHub CLI) + Git identity check
    - Playwright + Chromium for web PR visual evidence
    - Mobile stack (JDK 17, Android Studio, ANDROID_HOME/adb/emulator/AVD, eas-cli + auth)
    - Cloud CLIs (wrangler + auth, optional vercel & @github/copilot)
    - GitHub CLI auth, Atlassian/Stitch/Cloudflare MCP checks, repo cloning & npm install
    - Non-destructive .env.local initialization from templates + secrets checklist
    - AI skills sync (onboard, automated-pr-creator, pr-autopilot)
    - Doctor Readiness Table + Confluence ENG Lesson 1 link

.PARAMETER WorkspaceRoot
    Root directory for YQ Web Studio repositories (default: C:\Development\yq-web-studio).

.PARAMETER DryRun
    Preview all checks and planned actions without modifying files, repos, or tools.

.PARAMETER SkipInstall
    Skip winget / npm / playwright installations and npm install steps.

.PARAMETER IncludeCopilot
    Also check/install the optional @github/copilot CLI package.

.PARAMETER IncludeVercel
    Also check/install the optional vercel CLI package.
#>
[CmdletBinding()]
param(
    [string]$WorkspaceRoot = 'C:\Development\yq-web-studio',
    [switch]$DryRun,
    [switch]$SkipInstall,
    [switch]$IncludeCopilot,
    [switch]$IncludeVercel
)

$ErrorActionPreference = 'Stop'

$ConfluenceLearningPathUrl = 'https://yqwebstudio.atlassian.net/wiki/spaces/ENG/pages/1507438'
$AtlassianSiteUrl = 'https://yqwebstudio.atlassian.net'
$AtlassianCloudId = '28d4c972-e577-4ff2-b3b0-4590408ed2a5'

$StudioRepos = @(
    [PSCustomObject]@{
        slug      = 'dqp'
        folder    = 'dqp'
        github    = 'YQ-Web-Studio/discount-quality-products'
        projectId = '16c87000-692d-419a-92fa-9d0e0f59e290'
        secrets   = 'WOOCOMMERCE_URL/KEY/SECRET, STRIPE_*, PAYPAL_*, TURNSTILE_*, RESEND_API_KEY, REVALIDATE_SECRET'
    },
    [PSCustomObject]@{
        slug      = 'fem-web'
        folder    = 'faizan-e-madina-frontend'
        github    = 'YQ-Web-Studio/faizane-madina-frontend'
        projectId = '5cc4f615-3759-4460-a7bd-16074b664241'
        secrets   = 'Strapi API URL & frontend public env values (ask Yusuf for .env.development)'
    },
    [PSCustomObject]@{
        slug      = 'fem-api'
        folder    = 'faizan-e-madina-backend'
        github    = 'YQ-Web-Studio/faizane-madina-backend'
        projectId = $null
        secrets   = 'Strapi APP_KEYS, API_TOKEN_SALT, ADMIN_JWT_SECRET, TRANSFER_TOKEN_SALT, JWT_SECRET, ENCRYPTION_KEY'
    },
    [PSCustomObject]@{
        slug      = 'yqws'
        folder    = 'yqwebstudio'
        github    = 'YQ-Web-Studio/yqwebstudio'
        projectId = 'efe16e18-e039-40e2-9ce8-4f3dd99f6f61'
        secrets   = 'Contact/Resend & site env values (ask Yusuf for .env.local)'
    },
    [PSCustomObject]@{
        slug      = 'ma-web'
        folder    = 'muslim-atlas-website'
        github    = 'Muslim-Atlas/website'
        projectId = 'bb85488d-4d6a-488e-b5d9-7969e411ae8e'
        secrets   = 'RESEND_API_KEY, WAITLIST_EMAIL_TO'
    },
    [PSCustomObject]@{
        slug      = 'ma-app'
        folder    = 'muslim-atlas-app'
        github    = 'Muslim-Atlas/app'
        projectId = $null
        secrets   = 'EXPO_PUBLIC_FIREBASE_*, EXPO_PUBLIC_GOOGLE_PLACES_API_KEY, EXPO_PUBLIC_QURAN_PROXY_URL, EXPO_PUBLIC_MAPBOX_ACCESS_TOKEN, RNMAPBOX_MAPS_DOWNLOAD_TOKEN'
    }
)

$StudioSkills = @('onboard', 'automated-pr-creator', 'pr-autopilot')
$DoctorRows = [System.Collections.Generic.List[object]]::new()

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host "=== $Title ===" -ForegroundColor Cyan
}

function Write-StepLog {
    param(
        [Parameter(Mandatory)][string]$Tag,
        [Parameter(Mandatory)][string]$Message,
        [ConsoleColor]$Color = [ConsoleColor]::Gray
    )
    Write-Host ("  [{0}] {1}" -f $Tag, $Message) -ForegroundColor $Color
}

function Add-DoctorRow {
    param(
        [Parameter(Mandatory)][string]$Check,
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'WARN', 'SKIP')][string]$Status,
        [Parameter(Mandatory)][string]$Detail
    )
    $DoctorRows.Add([PSCustomObject]@{
        Check  = $Check
        Status = $Status
        Detail = $Detail
    })
}

function Refresh-SessionPath {
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $combined = @($machinePath, $userPath) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    if ($combined.Count -gt 0) {
        $env:PATH = ($combined -join ';')
    }
}

function Get-GlobalNpmPackageVersion {
    param([Parameter(Mandatory)][string]$PackageName)
    $npmCmd = Get-Command npm -ErrorAction SilentlyContinue
    if (-not $npmCmd) { return $null }

    $npmDir = Split-Path -Path $npmCmd.Source -Parent
    $pkgJsonPath = Join-Path $npmDir (Join-Path 'node_modules' (Join-Path $PackageName 'package.json'))
    if (Test-Path -LiteralPath $pkgJsonPath) {
        try {
            $pkg = Get-Content -LiteralPath $pkgJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            return $pkg.version
        } catch {
            return $null
        }
    }
    return $null
}

function Install-WingetPackage {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$DisplayName
    )
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would install $DisplayName via: winget install --id $Id -e --accept-package-agreements --accept-source-agreements" Yellow
        return $false
    }
    if ($SkipInstall) {
        Write-StepLog 'SKIP' "$DisplayName missing (-SkipInstall set). Manual: winget install --id $Id -e" Yellow
        return $false
    }

    $wingetCmd = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $wingetCmd) {
        Write-StepLog 'WARN' "winget is not available. Install $DisplayName manually: winget install --id $Id -e" Yellow
        return $false
    }

    Write-StepLog 'INSTALL' "Installing $DisplayName ($Id) via winget..." Cyan
    try {
        & winget install --id $Id -e --accept-package-agreements --accept-source-agreements --silent
        if ($LASTEXITCODE -eq 0) {
            Refresh-SessionPath
            Write-StepLog 'OK' "Installed $DisplayName." Green
            return $true
        }
        Write-StepLog 'WARN' "winget exited with code $LASTEXITCODE (UAC/elevation may have blocked unattended install)." Yellow
        Write-StepLog 'FALLBACK' "Run manually in an elevated PowerShell: winget install --id $Id -e" Yellow
    } catch {
        Write-StepLog 'WARN' "Failed to run winget for ${DisplayName}: $($_.Exception.Message)" Yellow
        Write-StepLog 'FALLBACK' "Run manually: winget install --id $Id -e" Yellow
    }
    return $false
}

function Install-GlobalNpmPackage {
    param(
        [Parameter(Mandatory)][string]$PackageName,
        [Parameter(Mandatory)][string]$CommandName
    )
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would install $PackageName via: npm install -g $PackageName" Yellow
        return $false
    }
    if ($SkipInstall) {
        Write-StepLog 'SKIP' "$PackageName missing (-SkipInstall set). Manual: npm install -g $PackageName" Yellow
        return $false
    }

    $npmCmd = Get-Command npm -ErrorAction SilentlyContinue
    if (-not $npmCmd) {
        Write-StepLog 'WARN' "npm not found yet; install Node.js first, then run: npm install -g $PackageName" Yellow
        return $false
    }

    Write-StepLog 'INSTALL' "Installing $PackageName globally via npm..." Cyan
    try {
        & npm install -g $PackageName
        if ($LASTEXITCODE -eq 0 -and (Get-Command $CommandName -ErrorAction SilentlyContinue)) {
            Write-StepLog 'OK' "Installed $PackageName." Green
            return $true
        }
        Write-StepLog 'WARN' "npm install -g $PackageName exited with code $LASTEXITCODE." Yellow
        Write-StepLog 'FALLBACK' "Run manually: npm install -g $PackageName" Yellow
    } catch {
        Write-StepLog 'WARN' "Failed to install ${PackageName}: $($_.Exception.Message)" Yellow
        Write-StepLog 'FALLBACK' "Run manually: npm install -g $PackageName" Yellow
    }
    return $false
}

Write-Host ''
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host '  YQ Web Studio — Zero-to-Hero Windows Bootstrap' -ForegroundColor Cyan
Write-Host '============================================================' -ForegroundColor Cyan
Write-Host ("  WorkspaceRoot : {0}" -f $WorkspaceRoot)
Write-Host ("  Mode          : {0}" -f $(if ($DryRun) { 'DRY-RUN (no changes will be made)' } else { 'APPLY' }))

# ---------------------------------------------------------------------------
# 1. Core CLIs & Git Identity
# ---------------------------------------------------------------------------
Write-Section '1. Core Developer CLIs & Git Identity'

# Git
$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if (-not $gitCmd) {
    $null = Install-WingetPackage -Id 'Git.Git' -DisplayName 'Git'
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
}
if ($gitCmd) {
    $gitVer = (& git --version 2>$null | Select-Object -First 1)
    Write-StepLog 'PASS' "$gitVer" Green
    Add-DoctorRow -Check 'Git' -Status 'PASS' -Detail $gitVer

    $gitName = (& git config --global user.name 2>$null | Select-Object -First 1)
    $gitEmail = (& git config --global user.email 2>$null | Select-Object -First 1)
    if ([string]::IsNullOrWhiteSpace($gitName) -or [string]::IsNullOrWhiteSpace($gitEmail)) {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' 'Would prompt/set git config --global user.name and user.email' Yellow
            Add-DoctorRow -Check 'Git Identity' -Status 'FAIL' -Detail 'Missing user.name or user.email'
        } elseif ([Environment]::UserInteractive) {
            if ([string]::IsNullOrWhiteSpace($gitName)) {
                $inputName = Read-Host '  Enter your full name for Git commits (git config --global user.name)'
                if (-not [string]::IsNullOrWhiteSpace($inputName)) {
                    & git config --global user.name $inputName.Trim()
                    $gitName = $inputName.Trim()
                }
            }
            if ([string]::IsNullOrWhiteSpace($gitEmail)) {
                $inputEmail = Read-Host '  Enter your email for Git commits (git config --global user.email)'
                if (-not [string]::IsNullOrWhiteSpace($inputEmail)) {
                    & git config --global user.email $inputEmail.Trim()
                    $gitEmail = $inputEmail.Trim()
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($gitName) -and -not [string]::IsNullOrWhiteSpace($gitEmail)) {
                Write-StepLog 'PASS' "Git identity: $gitName <$gitEmail>" Green
                Add-DoctorRow -Check 'Git Identity' -Status 'PASS' -Detail "$gitName <$gitEmail>"
            } else {
                Write-StepLog 'WARN' 'Git identity incomplete. Run: git config --global user.name "Your Name" && git config --global user.email "you@example.com"' Yellow
                Add-DoctorRow -Check 'Git Identity' -Status 'FAIL' -Detail 'Set git config --global user.name & user.email'
            }
        } else {
            Write-StepLog 'WARN' 'Git identity missing. Run: git config --global user.name "Your Name" && git config --global user.email "you@example.com"' Yellow
            Add-DoctorRow -Check 'Git Identity' -Status 'FAIL' -Detail 'Missing user.name / user.email'
        }
    } else {
        Write-StepLog 'PASS' "Git identity: $gitName <$gitEmail>" Green
        Add-DoctorRow -Check 'Git Identity' -Status 'PASS' -Detail "$gitName <$gitEmail>"
    }
} else {
    Write-StepLog 'FAIL' 'git not found. Fallback: winget install --id Git.Git -e' Red
    Add-DoctorRow -Check 'Git' -Status 'FAIL' -Detail 'Missing (winget install --id Git.Git -e)'
    Add-DoctorRow -Check 'Git Identity' -Status 'FAIL' -Detail 'git missing'
}

# Node.js (v22+)
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
$nodeVersionStr = $null
$nodeMajor = 0
if ($nodeCmd) {
    $nodeVersionStr = (& node -v 2>$null | Select-Object -First 1).Trim()
    if ($nodeVersionStr -match '^v?(\d+)\.') {
        $nodeMajor = [int]$Matches[1]
    }
}
if (-not $nodeCmd -or $nodeMajor -lt 22) {
    if ($nodeCmd -and $nodeMajor -lt 22) {
        Write-StepLog 'WARN' "Found Node $nodeVersionStr, but Node 22+ LTS is recommended." Yellow
    }
    $null = Install-WingetPackage -Id 'OpenJS.NodeJS.LTS' -DisplayName 'Node.js LTS (v22)'
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if ($nodeCmd) {
        $nodeVersionStr = (& node -v 2>$null | Select-Object -First 1).Trim()
        if ($nodeVersionStr -match '^v?(\d+)\.') {
            $nodeMajor = [int]$Matches[1]
        }
    }
}
if ($nodeCmd -and $nodeMajor -ge 22) {
    Write-StepLog 'PASS' "Node.js $nodeVersionStr" Green
    Add-DoctorRow -Check 'Node.js (v22+)' -Status 'PASS' -Detail $nodeVersionStr
} elseif ($nodeCmd) {
    Write-StepLog 'WARN' "Node.js $nodeVersionStr (upgrade to v22+ recommended)" Yellow
    Add-DoctorRow -Check 'Node.js (v22+)' -Status 'WARN' -Detail "$nodeVersionStr (< v22)"
} else {
    Write-StepLog 'FAIL' 'node not found. Fallback: winget install --id OpenJS.NodeJS.LTS -e' Red
    Add-DoctorRow -Check 'Node.js (v22+)' -Status 'FAIL' -Detail 'Missing (winget install --id OpenJS.NodeJS.LTS -e)'
}

# GitHub CLI + Auth
$ghCmd = Get-Command gh -ErrorAction SilentlyContinue
if (-not $ghCmd) {
    $null = Install-WingetPackage -Id 'GitHub.cli' -DisplayName 'GitHub CLI'
    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
}
if ($ghCmd) {
    $ghVer = (& gh --version 2>$null | Select-Object -First 1)
    Write-StepLog 'PASS' "$ghVer" Green
    Add-DoctorRow -Check 'GitHub CLI (gh)' -Status 'PASS' -Detail $ghVer
} else {
    Write-StepLog 'FAIL' 'gh not found. Fallback: winget install --id GitHub.cli -e' Red
    Add-DoctorRow -Check 'GitHub CLI (gh)' -Status 'FAIL' -Detail 'Missing (winget install --id GitHub.cli -e)'
}

$ghAuthed = $false
if ($ghCmd) {
    $previousPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $authOutput = & gh auth status 2>&1
    $authExit = $LASTEXITCODE
    $ErrorActionPreference = $previousPref

    if ($authExit -eq 0) {
        $ghAuthed = $true
        $acctLine = ($authOutput | Where-Object { $_ -match 'Logged in to github\.com' } | Select-Object -First 1)
        if (-not $acctLine) { $acctLine = 'Authenticated with github.com' }
        Write-StepLog 'PASS' $acctLine.ToString().Trim() Green
        Add-DoctorRow -Check 'GitHub Auth' -Status 'PASS' -Detail $acctLine.ToString().Trim()
    } else {
        Write-StepLog 'WARN' 'Not logged in to GitHub CLI.' Yellow
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' 'Would run: gh auth login --web' Yellow
            Add-DoctorRow -Check 'GitHub Auth' -Status 'FAIL' -Detail 'Logged out (run: gh auth login --web)'
        } else {
            Write-StepLog 'ACTION' 'Launching browser login: gh auth login --web' Cyan
            & gh auth login --web
            if ($LASTEXITCODE -eq 0) {
                $ghAuthed = $true
                Write-StepLog 'PASS' 'GitHub CLI authentication complete.' Green
                Add-DoctorRow -Check 'GitHub Auth' -Status 'PASS' -Detail 'Authenticated via web login'
            } else {
                Write-StepLog 'FAIL' 'gh auth login did not complete. Run manually: gh auth login --web' Red
                Add-DoctorRow -Check 'GitHub Auth' -Status 'FAIL' -Detail 'Login failed (run: gh auth login --web)'
            }
        }
    }
} else {
    Add-DoctorRow -Check 'GitHub Auth' -Status 'FAIL' -Detail 'gh CLI missing'
}

# ---------------------------------------------------------------------------
# 2. Web PR Visual Evidence (Playwright + Chromium)
# ---------------------------------------------------------------------------
Write-Section '2. Web PR Screenshots (Playwright + Chromium)'

$pwCacheDir = Join-Path $env:LOCALAPPDATA 'ms-playwright'
$chromiumDirs = @()
if (Test-Path -LiteralPath $pwCacheDir) {
    $chromiumDirs = @(Get-ChildItem -LiteralPath $pwCacheDir -Directory -Filter 'chromium-*' -ErrorAction SilentlyContinue)
}

if ($chromiumDirs.Count -eq 0) {
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' 'Would install Playwright Chromium via: npx --yes playwright install chromium' Yellow
    } elseif ($SkipInstall) {
        Write-StepLog 'SKIP' 'Playwright Chromium missing (-SkipInstall set). Manual: npx playwright install chromium' Yellow
    } elseif (Get-Command npx -ErrorAction SilentlyContinue) {
        Write-StepLog 'INSTALL' 'Installing Playwright Chromium browser for web PR screenshots...' Cyan
        try {
            & npx --yes playwright install chromium
            if (Test-Path -LiteralPath $pwCacheDir) {
                $chromiumDirs = @(Get-ChildItem -LiteralPath $pwCacheDir -Directory -Filter 'chromium-*' -ErrorAction SilentlyContinue)
            }
        } catch {
            Write-StepLog 'WARN' "Playwright Chromium install failed: $($_.Exception.Message)" Yellow
        }
    } else {
        Write-StepLog 'WARN' 'npx not found; install Node.js first, then run: npx playwright install chromium' Yellow
    }
}

if ($chromiumDirs.Count -gt 0) {
    $latestChromium = ($chromiumDirs | Sort-Object Name -Descending | Select-Object -First 1).Name
    Write-StepLog 'PASS' "Playwright Chromium ready ($latestChromium)" Green
    Add-DoctorRow -Check 'Playwright Chromium' -Status 'PASS' -Detail $latestChromium
} else {
    Write-StepLog 'WARN' 'Playwright Chromium missing. Fallback: npx playwright install chromium' Yellow
    Add-DoctorRow -Check 'Playwright Chromium' -Status 'FAIL' -Detail 'Missing (npx playwright install chromium)'
}

# ---------------------------------------------------------------------------
# 3. Mobile / Muslim Atlas Stack (JDK 17, Android Studio, SDK, AVD, EAS)
# ---------------------------------------------------------------------------
Write-Section '3. Mobile / Muslim Atlas Stack (Android + Expo/EAS)'

# JDK 17+
$javaCmd = Get-Command java -ErrorAction SilentlyContinue
$javaMajor = 0
$javaVerLine = $null
if ($javaCmd) {
    $previousPref = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $javaOut = & cmd /c 'java -version 2>&1'
    $ErrorActionPreference = $previousPref
    $javaVerLine = ($javaOut | Select-Object -First 1)
    if ($javaVerLine -match '"(\d+)[\.\d_]*"') {
        $javaMajor = [int]$Matches[1]
    }
}
if (-not $javaCmd -or $javaMajor -lt 17) {
    $null = Install-WingetPackage -Id 'EclipseAdoptium.Temurin.17.JDK' -DisplayName 'Temurin JDK 17'
    $javaCmd = Get-Command java -ErrorAction SilentlyContinue
    if ($javaCmd) {
        $previousPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $javaOut = & cmd /c 'java -version 2>&1'
        $ErrorActionPreference = $previousPref
        $javaVerLine = ($javaOut | Select-Object -First 1)
        if ($javaVerLine -match '"(\d+)[\.\d_]*"') {
            $javaMajor = [int]$Matches[1]
        }
    }
}
if ($javaCmd -and $javaMajor -ge 17) {
    Write-StepLog 'PASS' "Java ready ($javaVerLine)" Green
    Add-DoctorRow -Check 'JDK 17+' -Status 'PASS' -Detail "$javaVerLine"
} else {
    Write-StepLog 'WARN' 'JDK 17+ missing. Fallback: winget install --id EclipseAdoptium.Temurin.17.JDK -e' Yellow
    Add-DoctorRow -Check 'JDK 17+' -Status 'FAIL' -Detail 'Missing (winget install --id EclipseAdoptium.Temurin.17.JDK -e)'
}

# Android Studio
$studioExeCandidates = @(
    (Join-Path $env:ProgramFiles 'Android\Android Studio\bin\studio64.exe'),
    (Join-Path $env:LOCALAPPDATA 'Programs\Android Studio\bin\studio64.exe')
)
$studioExe = $studioExeCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $studioExe) {
    $null = Install-WingetPackage -Id 'Google.AndroidStudio' -DisplayName 'Android Studio'
    $studioExe = $studioExeCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if ($studioExe) {
    Write-StepLog 'PASS' "Android Studio installed ($studioExe)" Green
    Add-DoctorRow -Check 'Android Studio' -Status 'PASS' -Detail 'Installed'
} else {
    Write-StepLog 'WARN' 'Android Studio not found. Fallback: winget install --id Google.AndroidStudio -e' Yellow
    Add-DoctorRow -Check 'Android Studio' -Status 'FAIL' -Detail 'Missing (winget install --id Google.AndroidStudio -e)'
}

# Android SDK / platform-tools (adb) / emulator / AVD
$androidSdk = if ($env:ANDROID_HOME) { $env:ANDROID_HOME } else { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }
$adbExe = Get-Command adb -ErrorAction SilentlyContinue
if (-not $adbExe -and (Test-Path -LiteralPath (Join-Path $androidSdk 'platform-tools\adb.exe'))) {
    $adbExe = Get-Item -LiteralPath (Join-Path $androidSdk 'platform-tools\adb.exe')
}
$emuExe = Get-Command emulator -ErrorAction SilentlyContinue
if (-not $emuExe -and (Test-Path -LiteralPath (Join-Path $androidSdk 'emulator\emulator.exe'))) {
    $emuExe = Get-Item -LiteralPath (Join-Path $androidSdk 'emulator\emulator.exe')
}
$avdMgr = Get-Command avdmanager -ErrorAction SilentlyContinue
if (-not $avdMgr -and (Test-Path -LiteralPath (Join-Path $androidSdk 'cmdline-tools\latest\bin\avdmanager.bat'))) {
    $avdMgr = Get-Item -LiteralPath (Join-Path $androidSdk 'cmdline-tools\latest\bin\avdmanager.bat')
}

if ((Test-Path -LiteralPath $androidSdk) -and $adbExe -and $emuExe) {
    $envNote = if ($env:ANDROID_HOME) { 'ANDROID_HOME set' } else { "Set ANDROID_HOME=$androidSdk" }
    Write-StepLog 'PASS' "Android SDK + adb + emulator ready ($envNote)" Green
    Add-DoctorRow -Check 'Android SDK/adb' -Status $(if ($env:ANDROID_HOME) { 'PASS' } else { 'WARN' }) -Detail "$androidSdk ($envNote)"
} else {
    Write-StepLog 'WARN' "Android SDK/platform-tools/emulator incomplete at $androidSdk. Open Android Studio -> SDK Manager -> install Android SDK Platform-Tools & Android Emulator, and set ANDROID_HOME." Yellow
    Add-DoctorRow -Check 'Android SDK/adb' -Status 'FAIL' -Detail 'Open Android Studio SDK Manager (install platform-tools + emulator)'
}

$avdDir = Join-Path $HOME '.android\avd'
$avdNames = @()
if (Test-Path -LiteralPath $avdDir) {
    $avdNames = @(Get-ChildItem -LiteralPath $avdDir -Directory -Filter '*.avd' -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName })
}
if ($avdNames.Count -gt 0) {
    $avdList = $avdNames -join ', '
    Write-StepLog 'PASS' "Android AVD(s) ready: $avdList" Green
    Write-StepLog 'TIP'  'Intel/Windows emulator GPU tip: if emulator freezes/crashes, launch with: emulator -avd <NAME> -gpu swiftshader_indirect' DarkGray
    Add-DoctorRow -Check 'Android AVD' -Status 'PASS' -Detail $avdList
} else {
    Write-StepLog 'WARN' 'No Android Virtual Device (AVD) found.' Yellow
    if ($avdMgr -and -not $DryRun -and -not $SkipInstall) {
        Write-StepLog 'INFO' 'Create a Pixel_7 AVD via Android Studio -> Device Manager -> Create Device (recommended), or run:' Gray
        Write-StepLog 'CMD'  'avdmanager create avd -n Pixel_7 -k "system-images;android-35;google_apis;x86_64" -d pixel_7' Gray
    } else {
        Write-StepLog 'INFO' '1-step fix: Open Android Studio -> Device Manager -> Create Virtual Device (e.g. Pixel 7, API 34/35).' Gray
    }
    Write-StepLog 'TIP' 'Intel/Windows tip: launch emulator with -gpu swiftshader_indirect if graphics fail.' DarkGray
    Add-DoctorRow -Check 'Android AVD' -Status 'FAIL' -Detail 'Create Pixel_7 in Android Studio Device Manager'
}

# Expo / EAS CLI + Auth
$easCmd = Get-Command eas -ErrorAction SilentlyContinue
if (-not $easCmd) {
    $null = Install-GlobalNpmPackage -PackageName 'eas-cli' -CommandName 'eas'
    $easCmd = Get-Command eas -ErrorAction SilentlyContinue
}
if ($easCmd) {
    $easVer = Get-GlobalNpmPackageVersion -PackageName 'eas-cli'
    $easDetail = if ($easVer) { "eas-cli v$easVer" } else { $easCmd.Source }
    Write-StepLog 'PASS' $easDetail Green
    Add-DoctorRow -Check 'EAS CLI' -Status 'PASS' -Detail $easDetail

    $expoStatePath = Join-Path $HOME '.expo\state.json'
    $easAuthed = $false
    $easUser = $null
    if (Test-Path -LiteralPath $expoStatePath) {
        try {
            $expoState = Get-Content -LiteralPath $expoStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($expoState.auth -and $expoState.auth.sessionSecret) {
                $easAuthed = $true
                $easUser = $expoState.auth.username
            }
        } catch {}
    }

    if (-not $DryRun -and -not $easAuthed) {
        $previousPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $whoOut = & eas whoami 2>&1
        if ($LASTEXITCODE -eq 0 -and $whoOut) {
            $easAuthed = $true
            $easUser = ($whoOut | Select-Object -Last 1).ToString().Trim()
        }
        $ErrorActionPreference = $previousPref
    }

    if ($easAuthed) {
        $uLabel = if ($easUser) { "Logged in as $easUser" } else { 'Authenticated' }
        Write-StepLog 'PASS' "Expo/EAS Auth: $uLabel" Green
        Add-DoctorRow -Check 'EAS Auth' -Status 'PASS' -Detail $uLabel
    } elseif ($DryRun) {
        Write-StepLog 'DRY-RUN' 'Expo/EAS not signed in locally. Would prompt: eas login' Yellow
        Add-DoctorRow -Check 'EAS Auth' -Status 'WARN' -Detail 'Not signed in (run: eas login)'
    } else {
        Write-StepLog 'WARN' 'Not logged in to Expo/EAS. Run: eas login' Yellow
        Add-DoctorRow -Check 'EAS Auth' -Status 'WARN' -Detail 'Run: eas login'
    }
} else {
    Write-StepLog 'WARN' 'eas not installed. Fallback: npm install -g eas-cli' Yellow
    Add-DoctorRow -Check 'EAS CLI' -Status 'FAIL' -Detail 'Missing (npm install -g eas-cli)'
    Add-DoctorRow -Check 'EAS Auth' -Status 'FAIL' -Detail 'eas-cli missing'
}

# ---------------------------------------------------------------------------
# 4. Cloud / Hosting & Optional AI CLIs
# ---------------------------------------------------------------------------
Write-Section '4. Cloud / Hosting & Optional AI CLIs'

# Wrangler + Auth
$wranglerCmd = Get-Command wrangler -ErrorAction SilentlyContinue
if (-not $wranglerCmd) {
    $null = Install-GlobalNpmPackage -PackageName 'wrangler' -CommandName 'wrangler'
    $wranglerCmd = Get-Command wrangler -ErrorAction SilentlyContinue
}
if ($wranglerCmd) {
    $wranglerVer = Get-GlobalNpmPackageVersion -PackageName 'wrangler'
    $wranglerDetail = if ($wranglerVer) { "wrangler v$wranglerVer" } else { $wranglerCmd.Source }
    Write-StepLog 'PASS' $wranglerDetail Green
    Add-DoctorRow -Check 'Wrangler CLI' -Status 'PASS' -Detail $wranglerDetail

    $wranglerCfgCandidates = @(
        (Join-Path $env:APPDATA 'xdg.config\.wrangler\config\default.toml'),
        (Join-Path $HOME '.wrangler\config\default.toml')
    )
    $hasWranglerToken = -not [string]::IsNullOrWhiteSpace($env:CLOUDFLARE_API_TOKEN)
    if (-not $hasWranglerToken) {
        foreach ($cfg in $wranglerCfgCandidates) {
            if ((Test-Path -LiteralPath $cfg) -and ((Get-Content -LiteralPath $cfg -Raw) -match 'oauth_token')) {
                $hasWranglerToken = $true
                break
            }
        }
    }

    if ($hasWranglerToken) {
        Write-StepLog 'PASS' 'Cloudflare Wrangler auth token detected.' Green
        Add-DoctorRow -Check 'Wrangler Auth' -Status 'PASS' -Detail 'Authenticated (oauth_token/API token)'
    } elseif ($DryRun) {
        Write-StepLog 'DRY-RUN' 'Wrangler not authenticated locally. Run: wrangler login' Yellow
        Add-DoctorRow -Check 'Wrangler Auth' -Status 'WARN' -Detail 'Not signed in (run: wrangler login)'
    } else {
        Write-StepLog 'WARN' 'Wrangler not authenticated. Run: wrangler login' Yellow
        Add-DoctorRow -Check 'Wrangler Auth' -Status 'WARN' -Detail 'Run: wrangler login'
    }
} else {
    Write-StepLog 'WARN' 'wrangler not installed. Fallback: npm install -g wrangler' Yellow
    Add-DoctorRow -Check 'Wrangler CLI' -Status 'FAIL' -Detail 'Missing (npm install -g wrangler)'
    Add-DoctorRow -Check 'Wrangler Auth' -Status 'FAIL' -Detail 'wrangler missing'
}

# Optional Vercel CLI
$vercelCmd = Get-Command vercel -ErrorAction SilentlyContinue
if ($IncludeVercel -and -not $vercelCmd) {
    $null = Install-GlobalNpmPackage -PackageName 'vercel' -CommandName 'vercel'
    $vercelCmd = Get-Command vercel -ErrorAction SilentlyContinue
}
if ($vercelCmd) {
    $vercelVer = Get-GlobalNpmPackageVersion -PackageName 'vercel'
    $vercelDetail = if ($vercelVer) { "vercel v$vercelVer" } else { 'Installed' }
    Write-StepLog 'PASS' "$vercelDetail (optional)" Green
    Add-DoctorRow -Check 'Vercel CLI (opt)' -Status 'PASS' -Detail $vercelDetail
} else {
    Write-StepLog 'SKIP' 'Optional vercel CLI skipped (pass -IncludeVercel or run: npm i -g vercel).' DarkGray
    Add-DoctorRow -Check 'Vercel CLI (opt)' -Status 'SKIP' -Detail 'Optional (-IncludeVercel)'
}

# Optional GitHub Copilot CLI
$copilotCmd = Get-Command copilot -ErrorAction SilentlyContinue
if ($IncludeCopilot -and -not $copilotCmd) {
    $null = Install-GlobalNpmPackage -PackageName '@github/copilot' -CommandName 'copilot'
    $copilotCmd = Get-Command copilot -ErrorAction SilentlyContinue
}
if ($copilotCmd) {
    $copilotVer = Get-GlobalNpmPackageVersion -PackageName '@github/copilot'
    $copilotDetail = if ($copilotVer) { "@github/copilot v$copilotVer" } else { 'Installed' }
    Write-StepLog 'PASS' "$copilotDetail (optional)" Green
    Add-DoctorRow -Check 'Copilot CLI (opt)' -Status 'PASS' -Detail $copilotDetail
} else {
    Write-StepLog 'SKIP' 'Optional @github/copilot skipped (pass -IncludeCopilot to install).' DarkGray
    Add-DoctorRow -Check 'Copilot CLI (opt)' -Status 'SKIP' -Detail 'Optional (-IncludeCopilot)'
}

# ---------------------------------------------------------------------------
# 5. AI Agent MCPs & Plugins Verification
# ---------------------------------------------------------------------------
Write-Section '5. AI Agent MCPs & Plugins (Atlassian, Stitch, Cloudflare)'

$mcpConfigPaths = @(
    (Join-Path $HOME '.gemini\antigravity\mcp_config.json'),
    (Join-Path $HOME '.gemini\config\mcp_config.json')
)
$configuredMcpNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
foreach ($mcpPath in $mcpConfigPaths) {
    if (Test-Path -LiteralPath $mcpPath) {
        try {
            $mcpObj = Get-Content -LiteralPath $mcpPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($mcpObj.mcpServers) {
                foreach ($prop in $mcpObj.mcpServers.PSObject.Properties) {
                    $null = $configuredMcpNames.Add($prop.Name)
                }
            }
        } catch {}
    }
}

function Test-PluginOrMcp {
    param(
        [string]$Label,
        [string[]]$DirCandidates,
        [string[]]$McpKeys,
        [string]$Hint
    )
    $foundDir = $DirCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    $foundKey = $McpKeys | Where-Object {
        $k = $_
        @($configuredMcpNames | Where-Object { $_ -like "*$k*" }).Count -gt 0
    } | Select-Object -First 1

    if ($foundDir -or $foundKey) {
        Write-StepLog 'PASS' "$Label detected ($Hint)" Green
        Add-DoctorRow -Check $Label -Status 'PASS' -Detail "Installed ($Hint)"
    } else {
        Write-StepLog 'WARN' "$Label not detected locally. $Hint" Yellow
        Add-DoctorRow -Check $Label -Status 'WARN' -Detail $Hint
    }
}

Test-PluginOrMcp -Label 'Atlassian MCP' `
    -DirCandidates @((Join-Path $HOME '.gemini\antigravity\mcp\atlassian'), (Join-Path $HOME '.gemini\antigravity-ide\mcp\atlassian')) `
    -McpKeys @('atlassian') `
    -Hint "Antigravity Plugins Manager -> Atlassian -> Sign in ($AtlassianSiteUrl)"

Test-PluginOrMcp -Label 'Stitch MCP' `
    -DirCandidates @((Join-Path $HOME '.gemini\config\plugins\stitch'), (Join-Path $HOME '.gemini\antigravity\mcp\stitch_StitchMCP')) `
    -McpKeys @('stitch') `
    -Hint 'Antigravity Plugins Manager -> Stitch -> Sign in'

Test-PluginOrMcp -Label 'Cloudflare MCP' `
    -DirCandidates @((Join-Path $HOME '.gemini\config\plugins\cloudflare'), (Join-Path $HOME '.gemini\antigravity\mcp\cloudflare_cloudflare')) `
    -McpKeys @('cloudflare') `
    -Hint 'Antigravity Plugins Manager -> Cloudflare -> Sign in'

Write-Host ''
Write-Host '  CLI-only agent fallback (only if not using Antigravity Plugins Manager):' -ForegroundColor DarkGray
Write-Host '    { "mcpServers": { "atlassian": { "command": "npx", "args": ["-y", "mcp-remote", "https://mcp.atlassian.com/v1/sse"] } } }' -ForegroundColor DarkGray

# ---------------------------------------------------------------------------
# 6. Workspace Root, .agents/scripts, Repos & .agents/projects.json
# ---------------------------------------------------------------------------
Write-Section '6. Workspace & Studio Repositories'

$agentsDir = Join-Path $WorkspaceRoot '.agents'
$scriptsDir = Join-Path $agentsDir 'scripts'
$projectsJsonPath = Join-Path $agentsDir 'projects.json'

if (-not (Test-Path -LiteralPath $WorkspaceRoot)) {
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would create workspace root: $WorkspaceRoot" Yellow
    } else {
        New-Item -ItemType Directory -Path $WorkspaceRoot -Force | Out-Null
        Write-StepLog 'CREATE' "Created workspace root: $WorkspaceRoot" Green
    }
} else {
    Write-StepLog 'PASS' "Workspace root exists: $WorkspaceRoot" Green
}

if (-not (Test-Path -LiteralPath $scriptsDir)) {
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would create scripts folder: $scriptsDir" Yellow
    } else {
        New-Item -ItemType Directory -Path $scriptsDir -Force | Out-Null
        Write-StepLog 'CREATE' "Created scripts folder: $scriptsDir" Green
    }
}

$existingProjectsConfig = $null
if (Test-Path -LiteralPath $projectsJsonPath) {
    try {
        $existingProjectsConfig = Get-Content -LiteralPath $projectsJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Write-StepLog 'PASS' 'Existing .agents/projects.json preserved (untouched).' Green
        Add-DoctorRow -Check 'projects.json' -Status 'PASS' -Detail 'Exists (preserved)'
    } catch {
        Write-StepLog 'WARN' 'Existing .agents/projects.json could not be parsed; leaving untouched.' Yellow
        Add-DoctorRow -Check 'projects.json' -Status 'WARN' -Detail 'Exists (parse warning)'
    }
} else {
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would create $projectsJsonPath" Yellow
        Add-DoctorRow -Check 'projects.json' -Status 'WARN' -Detail 'Missing (would create)'
    } else {
        $newConfig = [ordered]@{
            masterRoot = $WorkspaceRoot
            atlassian  = [ordered]@{
                site    = $AtlassianSiteUrl
                cloudId = $AtlassianCloudId
            }
            projects   = @(
                foreach ($r in $StudioRepos) {
                    $repoPath = Join-Path $WorkspaceRoot $r.folder
                    [ordered]@{
                        slug          = $r.slug
                        folder        = $r.folder
                        junction      = $repoPath
                        targetPath    = $repoPath
                        github        = $r.github
                        defaultBranch = 'main'
                        projectId     = $r.projectId
                    }
                }
            )
        }
        $jsonText = $newConfig | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($projectsJsonPath, $jsonText + "`n", [System.Text.UTF8Encoding]::new($false))
        Write-StepLog 'CREATE' "Created $projectsJsonPath" Green
        Add-DoctorRow -Check 'projects.json' -Status 'PASS' -Detail 'Created'
    }
}

$presentRepos = [System.Collections.Generic.List[object]]::new()
$newlyClonedSlugs = [System.Collections.Generic.HashSet[string]]::new()

foreach ($repo in $StudioRepos) {
    $repoPath = Join-Path $WorkspaceRoot $repo.folder
    if (Test-Path -LiteralPath $repoPath) {
        $item = Get-Item -LiteralPath $repoPath -Force
        $kind = if ($item.LinkType) { $item.LinkType } else { 'Directory' }
        Write-StepLog 'PASS' ("{0,-8} -> {1} ({2}, preserved)" -f $repo.slug, $repoPath, $kind) Green
        $presentRepos.Add($repo)
        continue
    }

    $mappedTarget = $null
    if ($existingProjectsConfig -and $existingProjectsConfig.projects) {
        $match = $existingProjectsConfig.projects | Where-Object { $_.slug -eq $repo.slug } | Select-Object -First 1
        if ($match -and $match.targetPath -and (Test-Path -LiteralPath $match.targetPath)) {
            $mappedTarget = $match.targetPath
        }
    }

    if ($mappedTarget) {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' ("{0,-8} -> Would link junction {1} -> {2}" -f $repo.slug, $repoPath, $mappedTarget) Yellow
        } else {
            & cmd /c mklink /J "`"$repoPath`"" "`"$mappedTarget`"" | Out-Null
            if (Test-Path -LiteralPath $repoPath) {
                Write-StepLog 'LINK' ("{0,-8} -> Linked junction to {1}" -f $repo.slug, $mappedTarget) Green
                $presentRepos.Add($repo)
            } else {
                Write-StepLog 'WARN' ("{0,-8} -> Could not link junction to {1}" -f $repo.slug, $mappedTarget) Yellow
            }
        }
        continue
    }

    $accessible = $false
    if ($ghCmd -and $ghAuthed) {
        $previousPref = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & gh repo view $repo.github --json name *> $null
        $accessible = ($LASTEXITCODE -eq 0)
        $ErrorActionPreference = $previousPref
    }

    if ($accessible) {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' ("{0,-8} -> Would clone {1} into {2}" -f $repo.slug, $repo.github, $repoPath) Yellow
        } else {
            Write-StepLog 'CLONE' ("{0,-8} -> Cloning {1}..." -f $repo.slug, $repo.github) Cyan
            & gh repo clone $repo.github $repoPath
            if ($LASTEXITCODE -eq 0) {
                $null = $newlyClonedSlugs.Add($repo.slug)
                $presentRepos.Add($repo)
                Write-StepLog 'PASS' ("{0,-8} -> Cloned to {1}" -f $repo.slug, $repoPath) Green
            } else {
                Write-StepLog 'WARN' ("{0,-8} -> Clone failed for {1}" -f $repo.slug, $repo.github) Yellow
            }
        }
    } else {
        Write-StepLog 'SKIP' ("{0,-8} -> Not present and not accessible via gh ({1}); ask Yusuf for GitHub access." -f $repo.slug, $repo.github) Yellow
    }
}

$repoStatus = if ($presentRepos.Count -eq $StudioRepos.Count) { 'PASS' } elseif ($presentRepos.Count -gt 0) { 'WARN' } else { 'FAIL' }
Add-DoctorRow -Check 'Repositories' -Status $repoStatus -Detail ("{0}/{1} present in workspace" -f $presentRepos.Count, $StudioRepos.Count)

# ---------------------------------------------------------------------------
# 7. Dependencies (New Clones Only) & Safe .env.local Initialization
# ---------------------------------------------------------------------------
Write-Section '7. Dependencies & Safe .env.local Setup'

$secretsNeeded = [System.Collections.Generic.List[object]]::new()

foreach ($repo in $presentRepos) {
    $repoPath = Join-Path $WorkspaceRoot $repo.folder
    $pkgJson = Join-Path $repoPath 'package.json'

    if ($newlyClonedSlugs.Contains($repo.slug) -and (Test-Path -LiteralPath $pkgJson)) {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' ("{0,-8} -> Would run npm install in {1}" -f $repo.slug, $repoPath) Yellow
        } elseif ($SkipInstall) {
            Write-StepLog 'SKIP' ("{0,-8} -> Skipped npm install (-SkipInstall set)" -f $repo.slug) Yellow
        } else {
            Write-StepLog 'NPM' ("{0,-8} -> Running npm install..." -f $repo.slug) Cyan
            Push-Location -LiteralPath $repoPath
            try {
                & npm install
                if ($LASTEXITCODE -eq 0) {
                    Write-StepLog 'PASS' ("{0,-8} -> npm install complete" -f $repo.slug) Green
                } else {
                    Write-StepLog 'WARN' ("{0,-8} -> npm install exited with code $LASTEXITCODE" -f $repo.slug) Yellow
                }
            } finally {
                Pop-Location
            }
        }
    }

    $envLocalPath = Join-Path $repoPath '.env.local'
    $envPath = Join-Path $repoPath '.env'

    if (Test-Path -LiteralPath $envLocalPath) {
        Write-StepLog 'PASS' ("{0,-8} -> .env.local already exists (untouched)" -f $repo.slug) Green
    } elseif (Test-Path -LiteralPath $envPath) {
        Write-StepLog 'PASS' ("{0,-8} -> .env already exists (untouched)" -f $repo.slug) Green
    } else {
        $templateName = @('.env.example', '.env.local.example', '.env.production.sample') |
            Where-Object { Test-Path -LiteralPath (Join-Path $repoPath $_) } |
            Select-Object -First 1

        if ($templateName) {
            $templatePath = Join-Path $repoPath $templateName
            if ($DryRun) {
                Write-StepLog 'DRY-RUN' ("{0,-8} -> Would copy {1} -> .env.local" -f $repo.slug, $templateName) Yellow
            } else {
                Copy-Item -LiteralPath $templatePath -Destination $envLocalPath
                Write-StepLog 'CREATE' ("{0,-8} -> Created .env.local from {1}" -f $repo.slug, $templateName) Green
            }
            $secretsNeeded.Add([PSCustomObject]@{ Repo = $repo.slug; Secrets = $repo.secrets })
        } else {
            Write-StepLog 'INFO' ("{0,-8} -> No .env.local or template found; ask Yusuf if secrets are needed." -f $repo.slug) DarkGray
            $secretsNeeded.Add([PSCustomObject]@{ Repo = $repo.slug; Secrets = $repo.secrets })
        }
    }
}

if ($secretsNeeded.Count -gt 0) {
    Write-Host ''
    Write-Host '  Secrets to request from Yusuf (never commit .env* files):' -ForegroundColor Yellow
    foreach ($item in $secretsNeeded) {
        Write-Host ("    - {0,-8}: {1}" -f $item.Repo, $item.Secrets) -ForegroundColor Yellow
    }
}

# ---------------------------------------------------------------------------
# 8. Sync AI Skills -> $HOME\.gemini\config\skills\
# ---------------------------------------------------------------------------
Write-Section '8. AI Skills Sync'

$targetSkillsRoot = Join-Path $HOME '.gemini\config\skills'
$candidateSkillSources = @(
    (Join-Path $PSScriptRoot '..\skills'),
    (Join-Path $WorkspaceRoot '.github\.agents\skills'),
    (Join-Path $WorkspaceRoot 'yqws-dot-github\.agents\skills')
)
$skillsSource = $candidateSkillSources | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

if (-not $skillsSource -and -not $DryRun -and $gitCmd) {
    $tempOrgDir = Join-Path $env:TEMP 'yqws-dot-github-skills'
    if (Test-Path -LiteralPath (Join-Path $tempOrgDir '.git')) {
        & git -C $tempOrgDir pull --ff-only --quiet 2>$null
    } elseif ($ghCmd -and $ghAuthed) {
        if (Test-Path -LiteralPath $tempOrgDir) { Remove-Item -LiteralPath $tempOrgDir -Recurse -Force }
        & gh repo clone 'YQ-Web-Studio/.github' $tempOrgDir -- --depth 1 --quiet 2>$null
    } else {
        if (Test-Path -LiteralPath $tempOrgDir) { Remove-Item -LiteralPath $tempOrgDir -Recurse -Force }
        & git clone --depth 1 --quiet 'https://github.com/YQ-Web-Studio/.github.git' $tempOrgDir 2>$null
    }
    $clonedSkillsPath = Join-Path $tempOrgDir '.agents\skills'
    if (Test-Path -LiteralPath $clonedSkillsPath) {
        $skillsSource = $clonedSkillsPath
    }
}

if (-not (Test-Path -LiteralPath $targetSkillsRoot)) {
    if ($DryRun) {
        Write-StepLog 'DRY-RUN' "Would create skills directory: $targetSkillsRoot" Yellow
    } else {
        New-Item -ItemType Directory -Path $targetSkillsRoot -Force | Out-Null
    }
}

$installedSkillsCount = 0
foreach ($skillName in $StudioSkills) {
    $destSkillDir = Join-Path $targetSkillsRoot $skillName
    $destSkillMd = Join-Path $destSkillDir 'SKILL.md'
    $srcSkillDir = if ($skillsSource) { Join-Path $skillsSource $skillName } else { $null }

    if ($srcSkillDir -and (Test-Path -LiteralPath $srcSkillDir)) {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' "Would sync skill '$skillName' -> $destSkillDir" Yellow
            if (Test-Path -LiteralPath $destSkillMd) { $installedSkillsCount++ }
        } else {
            New-Item -ItemType Directory -Path $destSkillDir -Force | Out-Null
            Copy-Item -Path (Join-Path $srcSkillDir '*') -Destination $destSkillDir -Recurse -Force
            Write-StepLog 'SYNC' "Synced '$skillName' -> $destSkillDir" Green
            $installedSkillsCount++
        }
    } elseif (Test-Path -LiteralPath $destSkillMd) {
        Write-StepLog 'PASS' "Skill '$skillName' already present in $destSkillDir" Green
        $installedSkillsCount++
    } else {
        if ($DryRun) {
            Write-StepLog 'DRY-RUN' "Would fetch & sync '$skillName' from YQ-Web-Studio/.github/.agents/skills/" Yellow
        } else {
            Write-StepLog 'WARN' "Skill '$skillName' not found in YQ-Web-Studio/.github/.agents/skills/ yet." Yellow
        }
    }
}

$skillsStatus = if ($installedSkillsCount -eq $StudioSkills.Count) { 'PASS' } elseif ($installedSkillsCount -gt 0) { 'WARN' } else { 'FAIL' }
Add-DoctorRow -Check 'AI Skills' -Status $skillsStatus -Detail ("{0}/{1} installed (onboard, automated-pr-creator, pr-autopilot)" -f $installedSkillsCount, $StudioSkills.Count)

# ---------------------------------------------------------------------------
# 9. Doctor Readiness Table & End-to-End Pipeline Summary
# ---------------------------------------------------------------------------
Write-Section 'Doctor Readiness Table'
$DoctorRows | Format-Table -Property Check, Status, Detail -AutoSize | Out-String | Write-Host

Write-Host 'End-to-End Ticket Pipeline Ready Check:' -ForegroundColor Cyan
Write-Host '  Jira Ticket (Atlassian MCP) -> Code + Tests -> Web (Playwright) / Mobile (AVD + adb) Screenshots' -ForegroundColor White
Write-Host '  -> automated-pr-creator -> pr-autopilot -> Jira Code Review' -ForegroundColor White
Write-Host ''
Write-Host 'Next Step -> Start Confluence ENG Lesson 1 (YQ Web Studio Learning Path):' -ForegroundColor Cyan
Write-Host "  $ConfluenceLearningPathUrl" -ForegroundColor White
Write-Host ''
