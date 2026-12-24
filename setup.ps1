<#
.SYNOPSIS
    Web-dev terminal setup for Windows 11, with a MAS-style console menu.

.USAGE
    One-liner (any PC, downloads the latest version):
        irm https://raw.githubusercontent.com/rnldvrgl/terminal-setup/main/install.ps1 | iex

    From a local copy:
        powershell -ExecutionPolicy Bypass -File .\setup.ps1          # menu
        powershell -ExecutionPolicy Bypass -File .\setup.ps1 -All     # install everything, no menu
        pwsh -File .\setup.ps1 -Export                                # save this PC's configs into .\config

    Safe to re-run: installed apps are skipped, replaced configs get timestamped .bak backups.
    Keep this file ASCII-only: Windows PowerShell 5.1 misreads non-ASCII in BOM-less scripts.
#>
param(
    [switch]$All,         # install every component without showing the menu
    [ValidateSet('Ask', 'Edge', 'Firefox', 'Dia', 'Skip')]
    [string]$Browser = 'Ask',   # main browser; with -All, 'Ask' means skip so nothing waits for input
    [switch]$Tailscale,   # install Tailscale without asking
    [switch]$Bitwarden,   # install Bitwarden without asking
    [switch]$Check,       # health check only, changes nothing
    [string]$Dev,         # developer tools to install, e.g. -Dev 'Docker,Python'
    [ValidateSet('All', 'User', 'System')]
    [string]$RepairPath,  # fix bad PATH entries, asking about each one
    [switch]$Export       # copy this PC's configs into .\config and exit
)

# 'Continue' on purpose: under 5.1, 'Stop' turns any native-exe stderr output (winget/fnm progress) into a fatal error
$ErrorActionPreference = 'Continue'
$script:failed = @()
$RepoUrl          = 'https://github.com/rnldvrgl/terminal-setup'
$ConfigDir        = Join-Path $PSScriptRoot 'config'
$TerminalSettings = "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
$VSCodeSettings   = "$env:APPDATA\Code\User\settings.json"

# ============================================================== helpers
function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    $msg" -ForegroundColor Green }
function Write-Warn2($msg){ Write-Host "    $msg" -ForegroundColor Yellow }

function Update-SessionPath {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
                [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Get-PwshExe {
    $exe = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
    if (Test-Path $exe) { return $exe }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

# PowerShell 7's profile folder (follows OneDrive Documents redirection if enabled)
function Get-PwshProfileDir {
    $pwsh = Get-PwshExe
    if (-not $pwsh) { return $null }
    $p = & $pwsh -NoProfile -Command '$PROFILE.CurrentUserCurrentHost'
    return (Split-Path $p.Trim())
}

function Copy-WithBackup($source, $dest) {
    $dir = Split-Path $dest
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    if (Test-Path $dest) {
        if ((Get-FileHash $source).Hash -eq (Get-FileHash $dest).Hash) { Write-Ok "unchanged: $dest"; return }
        $bak = "$dest.$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"   # timestamped so re-runs never overwrite an older backup
        Copy-Item $dest $bak -Force
        Write-Warn2 "backed up existing -> $bak"
    }
    Copy-Item $source $dest -Force
    Write-Ok "wrote: $dest"
}

# ============================================================== components
$Apps = @(
    @{ Id = 'Microsoft.PowerShell';      Name = 'PowerShell 7'; Command = 'pwsh' }
    @{ Id = 'Microsoft.WindowsTerminal'; Name = 'Windows Terminal'; Command = 'wt' }
    @{ Id = 'Microsoft.VisualStudioCode'; Name = 'VS Code'; Command = 'code' }
    @{ Id = 'JanDeDobbeleer.OhMyPosh';   Name = 'oh-my-posh (prompt)'; Command = 'oh-my-posh' }
    @{ Id = 'Git.Git';                   Name = 'Git'; Command = 'git' }
    @{ Id = 'junegunn.fzf';              Name = 'fzf (fuzzy finder)'; Command = 'fzf' }
    @{ Id = 'Schniz.fnm';                Name = 'fnm (Node version manager)'; Command = 'fnm' }
    @{ Id = 'ajeetdsouza.zoxide';        Name = 'zoxide (smart cd)'; Command = 'zoxide' }
    @{ Id = 'GitHub.cli';                Name = 'GitHub CLI'; Command = 'gh' }
    @{ Id = 'JesseDuffield.lazygit';     Name = 'lazygit'; Command = 'lazygit' }
    @{ Id = 'dandavison.delta';          Name = 'delta (git diffs)'; Command = 'delta' }
    @{ Id = 'BurntSushi.ripgrep.MSVC';   Name = 'ripgrep'; Command = 'rg' }
    @{ Id = 'sharkdp.fd';                Name = 'fd'; Command = 'fd' }
    @{ Id = 'sharkdp.bat';               Name = 'bat'; Command = 'bat' }
)

# Installs one winget package. Returns $true if it is installed afterwards.
function Install-WingetApp($app, [switch]$SkipCheck) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Warn2 "winget not found, skipped $($app.Name). Update 'App Installer' from the Microsoft Store."
        $script:failed += $app.Name; return $false
    }
    $id = @('-e', '--id', $app.Id, '--source', 'winget', '--accept-source-agreements')
    if (-not $SkipCheck) {
        $found = $app.Command -and (Get-Command $app.Command -ErrorAction SilentlyContinue)
        if (-not $found) { winget list @id *> $null; $found = $LASTEXITCODE -eq 0 }
        if ($found) { Write-Ok "already installed: $($app.Name)"; return $true }
    }
    Write-Host "    installing: $($app.Name) ..."
    winget install @id --silent --accept-package-agreements *> $null
    # 0x8A15007D: winget refuses per-user portable apps from an admin terminal, so install for all users instead
    if ($LASTEXITCODE -eq -1978335107) { winget install @id --scope machine --silent --accept-package-agreements *> $null }
    if ($LASTEXITCODE -eq 0) { Write-Ok "installed: $($app.Name)"; return $true }
    Write-Warn2 ("FAILED: {0} (exit 0x{1:X8}; run 'winget install -e --id {2}' to see why)" -f $app.Name, $LASTEXITCODE, $app.Id)
    $script:failed += $app.Name
    return $false
}

function Install-Apps {
    Write-Step 'Installing apps with winget'
    foreach ($app in $Apps) { [void](Install-WingetApp $app) }
    Update-SessionPath
}

$Extras = @(
    @{ Id = 'Tailscale.Tailscale'; Name = 'Tailscale (reach your other PCs)' }
    @{ Id = 'Bitwarden.Bitwarden'; Name = 'Bitwarden (password manager)' }
)

function Install-Extras {
    Write-Step 'Optional apps'
    foreach ($app in $Extras) {
        $want = ($app.Id -like 'Tailscale*' -and $Tailscale) -or ($app.Id -like 'Bitwarden*' -and $Bitwarden)
        if (-not $want -and -not $All) { $want = (Read-Host "    Install $($app.Name)? [y/N]").Trim() -match '^y' }
        if ($want) { [void](Install-WingetApp $app) } else { Write-Ok "skipped: $($app.Name)" }
    }
    Update-SessionPath
}

# Dia has no winget package (gnome.Dia is an unrelated diagram editor), so its official site is opened instead.
$Browsers = @(
    @{ Key = 'Edge';    Name = 'Microsoft Edge';  StartName = 'Microsoft Edge'; Id = 'Microsoft.Edge';  Exe = 'msedge.exe';  Appx = 'Microsoft.MicrosoftEdge.Stable'; Sync = 'Settings > Profiles > Sync (Microsoft account)' }
    @{ Key = 'Firefox'; Name = 'Mozilla Firefox'; StartName = 'Firefox'; Id = 'Mozilla.Firefox'; Exe = 'firefox.exe'; Appx = 'Mozilla.Firefox';                Sync = 'Settings > Sync (Mozilla account)' }
    @{ Key = 'Dia';     Name = 'Dia';             StartName = 'Dia'; Url = 'https://www.diabrowser.com'; Exe = 'dia.exe'; Appx = 'TheBrowserCompany.Dia';  Sync = 'sign in to Dia, then look for Sync in its settings' }
)

function Test-BrowserInstalled($b) {
    foreach ($root in 'HKLM:', 'HKCU:') {
        $key = "$root\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$($b.Exe)"
        $exe = (Get-ItemProperty $key -ErrorAction SilentlyContinue).'(default)'
        if ($exe -and (Test-Path -LiteralPath $exe.Trim('"'))) { return $true }
    }
    return [bool](Get-AppxPackage -Name $b.Appx -ErrorAction SilentlyContinue)
}

function Install-Browser {
    Write-Step 'Main browser'
    $pick = $Browser
    if ($pick -eq 'Ask') {
        if ($All) { Write-Ok 'skipped (add -Browser Edge, Firefox or Dia)'; return }
        for ($i = 0; $i -lt $Browsers.Count; $i++) {
            $note = if (Test-BrowserInstalled $Browsers[$i]) { ' (installed)' } else { '' }
            Write-Host "    [$($i + 1)] $($Browsers[$i].Name)$note"
        }
        do { $n = (Read-Host '    Choose 1-3, or Enter to skip').Trim() } until ($n -match '^[1-3]?$')
        $pick = if ($n) { $Browsers[[int]$n - 1].Key } else { 'Skip' }
    }
    if ($pick -eq 'Skip') { Write-Ok 'skipped'; return }
    $b = $Browsers | Where-Object { $_.Key -eq $pick }
    if (Test-BrowserInstalled $b) { Write-Ok "already installed: $($b.Name)" }
    elseif ($b.Id) {
        if (-not (Install-WingetApp $b -SkipCheck)) { return }
    } else { Start-Process $b.Url; Write-Warn2 "$($b.Name): download it from the page that just opened ($($b.Url))" }
    Write-Ok "turn on sync: $($b.Sync)"
    Write-Ok 'make it the default: Windows Settings > Apps > Default apps'
}

# Opens an app through Explorer, so it starts as the normal user even from an admin terminal.
function Open-App($name) {
    $entry = Get-StartApps | Where-Object { $_.Name -eq $name } | Select-Object -First 1
    if (-not $entry) { return $false }
    Start-Process explorer.exe "shell:AppsFolder\$($entry.AppID)"
    return $true
}

function Show-SyncGuide {
    Write-Step 'Accounts and sync (sign in once per PC)'
    Write-Host '    For each app: Enter = open it, S = skip. No passwords are read or saved by this script.'
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        gh auth status *> $null
        if ($LASTEXITCODE -eq 0) { Write-Ok 'GitHub CLI: signed in' }
        elseif ((Read-Host "`n    GitHub CLI: sign in [Enter/S]").Trim() -notmatch '^s') { gh auth login --web --git-protocol https }
    }
    $steps = @(@{ App = 'Visual Studio Code'; Do = 'Accounts icon > Backup and Sync Settings (GitHub account)' })
    foreach ($b in $Browsers) { $steps += @{ App = $b.StartName; Do = $b.Sync } }
    $steps += @{ App = 'Tailscale'; Do = 'tray icon > Log in' }
    $steps += @{ App = 'Bitwarden'; Do = 'log in, and turn on two-step login in the web vault' }
    $installed = @(Get-StartApps | ForEach-Object { $_.Name })
    foreach ($step in $steps) {
        if ($installed -notcontains $step.App) { Write-Host "    not installed: $($step.App)" -ForegroundColor DarkGray; continue }
        Write-Host "`n    $($step.App): $($step.Do)"
        if ((Read-Host '    Open it? [Enter/S]').Trim() -notmatch '^s') { [void](Open-App $step.App) }
    }
    Write-Host "`n    Terminal settings sync through this repo: Export on one PC and push, then run setup on the other."
}

# Installed system-wide, not just per-user: an elevated (admin) Windows Terminal cannot see
# per-user fonts and shows "Unable to find the following fonts: JetBrainsMono NFM".
function Install-NerdFont {
    Write-Step 'Installing JetBrainsMono Nerd Font (system-wide)'
    $userFonts = "$env:LOCALAPPDATA\Microsoft\Windows\Fonts"
    if (Test-Path "$env:WINDIR\Fonts\JetBrainsMonoNerdFontMono-Regular.ttf") { Write-Ok 'already installed'; return }
    if (-not (Test-Path "$userFonts\JetBrainsMonoNerdFontMono-Regular.ttf")) {
        if (-not (Get-Command oh-my-posh -ErrorAction SilentlyContinue)) {
            Write-Warn2 'oh-my-posh not found (install Apps first), skipped'; $script:failed += 'font'; return
        }
        oh-my-posh font install JetBrainsMono   # per-user download/install
    }
    Write-Host '    copying to C:\Windows\Fonts (approve the UAC prompt) ...'
    $log = Join-Path $env:TEMP 'terminal-setup-fonts.log'
    $helper = Join-Path $PSScriptRoot 'scripts\install-fonts-system.ps1'
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$helper`" -SourceDir `"$userFonts`" -Filter `"JetBrainsMono*NerdFont*`" -LogFile `"$log`""
    try {
        Start-Process powershell.exe -ArgumentList $argList -Verb RunAs -Wait
        if (Test-Path "$env:WINDIR\Fonts\JetBrainsMonoNerdFontMono-Regular.ttf") { Write-Ok "installed (log: $log)" }
        else { Write-Warn2 "system install failed, see $log"; $script:failed += 'font (system)' }
    } catch { Write-Warn2 'UAC declined: font is per-user only, so an admin Terminal will not find it'; $script:failed += 'font (system)' }
}

function Install-PSModules {
    Write-Step 'Installing PowerShell modules (Terminal-Icons, PSFzf)'
    $pwsh = Get-PwshExe
    if (-not $pwsh) { Write-Warn2 'PowerShell 7 not found (install Apps first), skipped'; $script:failed += 'modules'; return }
    $moduleScript = @'
Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
foreach ($m in 'Terminal-Icons', 'PSFzf') {
    if (Get-Module -ListAvailable -Name $m) { "    already installed: $m" }
    else { Install-Module -Name $m -Scope CurrentUser -Force; "    installed: $m" }
}
'@
    # -EncodedCommand: 5.1 strips quotes when passing a plain -Command string to another exe
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($moduleScript))
    & $pwsh -NoProfile -EncodedCommand $encoded
}

function Install-Profiles {
    Write-Step 'Applying PowerShell profiles and oh-my-posh theme'
    # lets your profile scripts run; throws harmlessly when this run itself uses -ExecutionPolicy Bypass
    try { Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force -ErrorAction Stop } catch { }
    $profileDir = Get-PwshProfileDir
    if (-not $profileDir) { Write-Warn2 'PowerShell 7 not found (install Apps first), skipped'; $script:failed += 'profiles'; return }
    foreach ($f in 'Microsoft.PowerShell_profile.ps1', 'profile.ps1', 'forest.omp.json') {
        Copy-WithBackup (Join-Path $ConfigDir $f) (Join-Path $profileDir $f)
    }
}

# startingDirectory is specific to one PC (a missing folder gives error 0x8007010b), so it is never shipped or exported.
function Remove-StartingDirectory([string]$json) {
    $prop = '"startingDirectory"\s*:\s*(?:null|"(?:[^"\\]|\\.)*")'
    $json = [regex]::Replace($json, ",\s*$prop", '')
    return [regex]::Replace($json, "$prop\s*,?\s*", '')
}

# Returns the repo settings plus any valid per-profile starting folders already set on this PC.
function Merge-StartingDirectory([string]$json, [string]$currentFile) {
    $json = Remove-StartingDirectory $json
    if (-not (Test-Path $currentFile)) { return $json }
    try { $current = [IO.File]::ReadAllText($currentFile) | ConvertFrom-Json -ErrorAction Stop }
    catch { Write-Warn2 'could not read current settings, starting folders not carried over'; return $json }
    foreach ($p in @($current.profiles.list)) {
        if (-not $p.guid -or -not $p.startingDirectory) { continue }
        $path = [Environment]::ExpandEnvironmentVariables($p.startingDirectory)
        if (-not (Test-Path -LiteralPath $path -PathType Container -ErrorAction SilentlyContinue)) {
            Write-Warn2 "dropped missing starting folder: $($p.startingDirectory)"; continue
        }
        $guidProp = "`"guid`": `"$($p.guid)`""
        $value = ConvertTo-Json ([string]$p.startingDirectory)
        $json = $json.Replace($guidProp, "`"startingDirectory`": $value,`n                $guidProp")
    }
    return $json
}

function Install-TerminalSettings {
    Write-Step 'Applying Windows Terminal settings'
    $json = [IO.File]::ReadAllText((Join-Path $ConfigDir 'windows-terminal-settings.json'))
    $merged = Join-Path $env:TEMP "terminal-settings-$PID.json"
    [IO.File]::WriteAllText($merged, (Merge-StartingDirectory $json $TerminalSettings), (New-Object System.Text.UTF8Encoding($false)))
    Copy-WithBackup $merged $TerminalSettings
    Remove-Item $merged -Force -ErrorAction SilentlyContinue
}

function Install-VSCodeSettings {
    Write-Step 'Applying VS Code terminal settings (only adds keys you do not already have)'
    $snippetFile = Join-Path $ConfigDir 'vscode-terminal-settings.jsonc'
    if (-not (Test-Path $snippetFile)) { Write-Warn2 'no vscode-terminal-settings.jsonc in config, skipped'; return }
    $snippet = [IO.File]::ReadAllLines($snippetFile) | Where-Object { $_.Trim() }
    $utf8 = New-Object System.Text.UTF8Encoding($false)   # VS Code wants UTF-8 without BOM
    if (-not (Test-Path $VSCodeSettings)) {
        New-Item -ItemType Directory -Force (Split-Path $VSCodeSettings) | Out-Null
        [IO.File]::WriteAllText($VSCodeSettings, "{`n" + ($snippet -join "`n") + "`n}`n", $utf8)
        Write-Ok "created: $VSCodeSettings"; return
    }
    $text = [IO.File]::ReadAllText($VSCodeSettings)
    $missing = @($snippet | Where-Object {
        $key = [regex]::Match($_, '"([^"]+)"').Groups[1].Value
        $text -notmatch [regex]::Escape("`"$key`"")
    })
    if ($missing.Count -eq 0) { Write-Ok 'all terminal settings already present'; return }
    Copy-Item $VSCodeSettings "$VSCodeSettings.$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
    # insert right after the opening brace; every line ends with a comma, which VS Code's JSONC allows
    $insert = "`n  // added by terminal-setup`n" + (($missing | ForEach-Object { '  ' + $_.Trim().TrimEnd(',') + ',' }) -join "`n")
    $text = $text.Insert($text.IndexOf('{') + 1, $insert)
    [IO.File]::WriteAllText($VSCodeSettings, $text, $utf8)
    Write-Ok "added $($missing.Count) setting(s) to $VSCodeSettings"
}

# Commits publish the author email, so offer GitHub's no-reply address instead of a personal one.
function Set-GitEmail {
    $current = git config --global user.email
    if ($current -like '*@users.noreply.github.com') { Write-Ok 'git email is already private'; return }
    if ($current -and $All) { Write-Warn2 'git email is a personal address; run without -All to switch to a private one'; return }
    $skip = if ($current) { "keep $current" } else { 'type an email instead' }
    $login = (Read-Host "    GitHub username, to use its private no-reply email (Enter to $skip)").Trim()
    if ($login -match '^[A-Za-z0-9-]+$') {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $user = Invoke-RestMethod "https://api.github.com/users/$login" -UseBasicParsing -ErrorAction Stop
            $email = "$($user.id)+$($user.login)@users.noreply.github.com"
            if ((Read-Host "    Use $email ? [Y/n]").Trim() -notmatch '^n') { git config --global user.email $email; Write-Ok "git email: $email"; return }
        } catch { Write-Warn2 "could not look up '$login' on GitHub: $($_.Exception.Message)" }
    } elseif ($login) { Write-Warn2 'that is not a valid GitHub username' }
    if (-not $current) { $e = (Read-Host '    git user.email (Enter to skip)').Trim(); if ($e) { git config --global user.email $e } }
}

function Install-GitConfig {
    Write-Step 'Configuring git (delta diffs, identity)'
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Write-Warn2 'git not found (install Apps first), skipped'; $script:failed += 'git config'; return }
    git config --global merge.conflictStyle zdiff3
    git config --global init.defaultBranch main
    if (Get-Command delta -ErrorAction SilentlyContinue) {
        git config --global core.pager delta
        git config --global interactive.diffFilter 'delta --color-only'
        git config --global delta.navigate true
        Write-Ok 'delta set as diff pager'
    } else { Write-Warn2 'delta not found (install Apps first), pager left unchanged'; $script:failed += 'delta pager' }
    if (-not (git config --global user.name))  { $n = Read-Host '    git user.name (Enter to skip)';  if ($n) { git config --global user.name $n } }
    Set-GitEmail
}

function Install-Node {
    Write-Step 'Installing Node LTS with fnm'
    if (-not (Get-Command fnm -ErrorAction SilentlyContinue)) { Write-Warn2 'fnm not found (install Apps first), skipped'; $script:failed += 'node'; return }
    fnm install --lts
    fnm default lts-latest
    Write-Ok 'Node LTS set as default'
}

# ============================================================== developer tools (nothing selected by default)
# No Command for Python, .NET and Java: Windows' Store stub, a runtime or another JDK would look like a match.
$DevTools = @(
    @{ Key = 'WSL';       Group = 'Containers and Linux'; Name = 'WSL with Ubuntu (admin, restart needed)' }
    @{ Key = 'Docker';    Group = 'Containers and Linux'; Name = 'Docker Desktop (adds WSL; large companies need a paid plan)'; Id = 'Docker.DockerDesktop'; Command = 'docker' }
    @{ Key = 'kubectl';   Group = 'Containers and Linux'; Name = 'kubectl (Kubernetes)'; Id = 'Kubernetes.kubectl'; Command = 'kubectl' }
    @{ Key = 'Python';    Group = 'Languages'; Name = 'Python 3.14';       Id = 'Python.Python.3.14' }
    @{ Key = 'PHP';       Group = 'Languages'; Name = 'PHP 8.5';           Id = 'PHP.PHP.8.5'; Command = 'php' }
    @{ Key = 'Composer';  Group = 'Languages'; Name = 'Composer (opens its download page; install PHP first)'; Url = 'https://getcomposer.org/download/'; Command = 'composer' }
    @{ Key = 'DotNet';    Group = 'Languages'; Name = '.NET SDK 10';       Id = 'Microsoft.DotNet.SDK.10' }
    @{ Key = 'Java';      Group = 'Languages'; Name = 'Java 25 (Temurin JDK)'; Id = 'EclipseAdoptium.Temurin.25.JDK' }
    @{ Key = 'Go';        Group = 'Languages'; Name = 'Go';                Id = 'GoLang.Go'; Command = 'go' }
    @{ Key = 'Rust';      Group = 'Languages'; Name = 'Rust (rustup)';     Id = 'Rustlang.Rustup'; Command = 'rustup' }
    @{ Key = 'pnpm';      Group = 'JavaScript'; Name = 'pnpm';             Id = 'pnpm.pnpm'; Command = 'pnpm' }
    @{ Key = 'Bun';       Group = 'JavaScript'; Name = 'Bun';              Id = 'Oven-sh.Bun'; Command = 'bun' }
    @{ Key = 'DBeaver';   Group = 'Databases and APIs'; Name = 'DBeaver (SQL databases)'; Id = 'DBeaver.DBeaver.Community' }
    @{ Key = 'Compass';   Group = 'Databases and APIs'; Name = 'MongoDB Compass'; Id = 'MongoDB.Compass.Full' }
    @{ Key = 'Postman';   Group = 'Databases and APIs'; Name = 'Postman (API testing)'; Id = 'Postman.Postman' }
    @{ Key = 'Bruno';     Group = 'Databases and APIs'; Name = 'Bruno (API testing, saves to files)'; Id = 'Bruno.Bruno' }
    @{ Key = 'GitHubDesktop'; Group = 'Editors and utilities'; Name = 'GitHub Desktop'; Id = 'GitHub.GitHubDesktop' }
    @{ Key = 'Cursor';    Group = 'Editors and utilities'; Name = 'Cursor (AI editor)'; Id = 'Anysphere.Cursor'; Command = 'cursor' }
    @{ Key = 'ClaudeCode'; Group = 'Editors and utilities'; Name = 'Claude Code'; Id = 'Anthropic.ClaudeCode'; Command = 'claude' }
    @{ Key = '7zip';      Group = 'Editors and utilities'; Name = '7-Zip'; Id = '7zip.7zip' }
    @{ Key = 'AWS';       Group = 'Cloud'; Name = 'AWS CLI';               Id = 'Amazon.AWSCLI'; Command = 'aws' }
    @{ Key = 'Azure';     Group = 'Cloud'; Name = 'Azure CLI';             Id = 'Microsoft.AzureCLI'; Command = 'az' }
    @{ Key = 'Terraform'; Group = 'Cloud'; Name = 'Terraform';             Id = 'Hashicorp.Terraform'; Command = 'terraform' }
)

function Test-Wsl {
    if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) { return $false }
    wsl.exe --status *> $null
    return $LASTEXITCODE -eq 0
}

# Returns $true if WSL is ready or will be after a restart.
function Install-Wsl {
    if (Test-Wsl) { Write-Ok 'already installed: WSL'; return $true }
    Write-Host '    installing: WSL with Ubuntu (approve the UAC prompt) ...'
    try {
        $p = Start-Process wsl.exe -ArgumentList '--install -d Ubuntu --no-launch' -Verb RunAs -Wait -PassThru -ErrorAction Stop
        # 3010 = success, restart required
        if ($p.ExitCode -in 0, 3010) { $script:restart = $true; Write-Ok 'installed: WSL. After restarting, open Ubuntu once to create its user.'; return $true }
        Write-Warn2 "FAILED: WSL (exit $($p.ExitCode); run 'wsl --install' in an admin terminal to see why)"
    } catch { Write-Warn2 'WSL skipped: admin prompt was declined or could not start' }
    $script:failed += 'WSL'
    return $false
}

function Install-DevTools($keys) {
    Write-Step 'Installing developer tools'
    $script:restart = $false
    $keys = @($keys)
    if ($keys -contains 'Docker' -and $keys -notcontains 'WSL' -and -not (Test-Wsl)) { Write-Ok 'Docker Desktop needs WSL, adding it'; $keys += 'WSL' }
    foreach ($tool in $DevTools) {   # list order, so WSL comes before Docker and PHP before Composer
        if ($keys -notcontains $tool.Key) { continue }
        if ($tool.Key -eq 'WSL') { $wslReady = Install-Wsl; continue }
        if ($tool.Key -eq 'Docker' -and $keys -contains 'WSL' -and -not $wslReady) { Write-Warn2 'Docker Desktop skipped: WSL is not installed'; $script:failed += 'Docker Desktop'; continue }
        if ($tool.Id) { [void](Install-WingetApp $tool); Update-SessionPath; continue }
        if (Get-Command $tool.Command -ErrorAction SilentlyContinue) { Write-Ok "already installed: $($tool.Key)"; continue }
        Start-Process $tool.Url
        Write-Warn2 "$($tool.Key): download it from the page that just opened ($($tool.Url))"
    }
    Write-Host ''
    if ($script:failed.Count) { Write-Warn2 "Finished with problems: $($script:failed -join ', ')" } else { Write-Ok 'Done. Open a new terminal to use the new tools.' }
    if ($script:restart) { Write-Warn2 'Restart Windows to finish installing WSL. This script will not restart it for you.' }
}

function Show-DevPicker {
    $keys = Select-Items 'Developer tools' $DevTools
    if (-not $keys) { return }
    Show-Header; $script:failed = @(); Install-DevTools $keys; Wait-Key
}

# ============================================================== PATH repair
# Lists PATH entries that are not folders. Kind: File, Missing, or NoDrive (drive not connected).
function Get-PathProblem([string]$raw) {
    foreach ($entry in ($raw -split ';')) {
        $path = [Environment]::ExpandEnvironmentVariables($entry.Trim().Trim('"'))
        if (-not $path -or (Test-Path -LiteralPath $path -PathType Container -ErrorAction SilentlyContinue)) { continue }
        $root = [IO.Path]::GetPathRoot($path)
        $kind = if (Test-Path -LiteralPath $path -ErrorAction SilentlyContinue) { 'File' }
                elseif ($root -and -not (Test-Path -LiteralPath $root -ErrorAction SilentlyContinue)) { 'NoDrive' }
                else { 'Missing' }
        [pscustomobject]@{ Entry = $entry; Path = $path; Kind = $kind }
    }
}

# Asks about each bad entry in one registry key. Backs up first and returns $true if PATH changed.
function Repair-PathKey($key, $label, $backupDir) {
    $raw = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $problems = @(Get-PathProblem $raw)
    if (-not $problems.Count) { Write-Ok "$label PATH: nothing to repair"; return $false }
    $entries = New-Object System.Collections.Generic.List[string]
    foreach ($e in ($raw -split ';')) { if ($e.Trim()) { $entries.Add($e) } }
    $changes = 0
    foreach ($p in $problems) {
        $i = $entries.IndexOf($p.Entry)
        if ($i -lt 0) { continue }
        Write-Host "`n    $label PATH: $($p.Path)"
        if ($p.Kind -eq 'File') {
            $folder = Split-Path $p.Entry.Trim().Trim('"')
            if ((Read-Host "    This is a file. Change it to its folder, $folder ? [y/N]").Trim() -notmatch '^y') { continue }
            $same = @($entries | Where-Object { $_.Trim().Trim('"').TrimEnd('\') -eq $folder.TrimEnd('\') })
            if ($same.Count) { $entries.RemoveAt($i) } else { $entries[$i] = $folder }
        } else {
            $why = if ($p.Kind -eq 'NoDrive') { 'Its drive is not connected. Keep it if you still use that drive.' } else { 'This folder does not exist.' }
            if ((Read-Host "    $why Remove this entry? [y/N]").Trim() -notmatch '^y') { continue }
            $entries.RemoveAt($i)
        }
        $changes++
    }
    if (-not $changes) { Write-Ok "$label PATH: unchanged"; return $false }
    $backup = Join-Path $backupDir "path-backup-$label-$(Get-Date -Format 'yyyyMMdd-HHmmss').txt"
    try {
        [IO.File]::WriteAllText($backup, $raw)
        $key.SetValue('Path', ($entries -join ';'), $key.GetValueKind('Path'))
    } catch { Write-Warn2 "$label PATH not changed: $($_.Exception.Message)"; return $false }
    Write-Ok "$label PATH: $changes change(s) saved. Old value: $backup"
    return $true
}

# Tells running programs that environment variables changed, so new terminals see the new PATH.
function Send-EnvironmentChange {
    if (-not ('TerminalSetup.Native' -as [type])) {
        Add-Type -Namespace TerminalSetup -Name Native -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);'
    }
    $result = [UIntPtr]::Zero
    [void][TerminalSetup.Native]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'Environment', 2, 2000, [ref]$result)
}

function Repair-Path([string]$scope = 'All') {
    Write-Step 'Repairing PATH (asks before each change)'
    $changed = $false
    if ($scope -ne 'System') {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
        try { if (Repair-PathKey $key 'User' $HOME) { $changed = $true } } finally { $key.Close() }
    }
    if ($scope -ne 'User') {
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if ($admin) {
            $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
            try { if (Repair-PathKey $key 'System' $HOME) { $changed = $true } } finally { $key.Close() }
        } elseif (@(Get-PathProblem ([Environment]::GetEnvironmentVariable('Path', 'Machine'))).Count) {
            Write-Host ''
            if ((Read-Host '    System PATH has entries to repair and needs admin rights. Open an admin window? [y/N]').Trim() -match '^y') {
                try { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -RepairPath System" }
                catch { Write-Warn2 'admin window was declined, System PATH unchanged' }
            }
        } else { Write-Ok 'System PATH: nothing to repair' }
    }
    if ($changed) { Send-EnvironmentChange; Write-Ok 'Open a new terminal to use the repaired PATH.' }
}

# ============================================================== health check (read-only)
function Write-Check([bool]$ok, $msg, $fix) {
    if ($ok) { Write-Host "    [ok]  $msg" -ForegroundColor Green; return }
    $script:issues++
    Write-Host "    [!!]  Needs attention - $msg" -ForegroundColor Yellow
    if ($fix) { Write-Host "          fix: $fix" -ForegroundColor Gray }
}

function Show-Health {
    $script:issues = 0
    Update-SessionPath
    Write-Step 'Apps'
    foreach ($app in $Apps) { Write-Check ([bool](Get-Command $app.Command -ErrorAction SilentlyContinue)) $app.Name 'menu 2 > Apps' }

    Write-Step 'PATH'
    $bad = 0
    foreach ($scope in 'User', 'Machine') {
        foreach ($p in @(Get-PathProblem ([Environment]::GetEnvironmentVariable('Path', $scope)))) {
            $bad++
            if ($p.Kind -eq 'File') { Write-Check $false "$scope PATH: $($p.Path) is a file, but PATH needs its folder" 'menu 7' }
            else { Write-Host "    [--]  $scope PATH: $($p.Path) does not exist (harmless leftover; menu 7 can remove it)" -ForegroundColor DarkGray }
        }
    }
    if (-not $bad) { Write-Check $true 'all folders exist' }

    Write-Step 'Terminal and PowerShell'
    if (Test-Path $TerminalSettings) {
        try {
            $wt = [IO.File]::ReadAllText($TerminalSettings) | ConvertFrom-Json -ErrorAction Stop
            Write-Check $true 'Terminal settings are readable'
            foreach ($p in @($wt.profiles.defaults) + @($wt.profiles.list)) {
                if (-not $p) { continue }
                $name = if ($p.name) { $p.name } else { 'defaults' }
                if ($p.startingDirectory) {
                    $dir = [Environment]::ExpandEnvironmentVariables($p.startingDirectory)
                    Write-Check (Test-Path -LiteralPath $dir -PathType Container -ErrorAction SilentlyContinue) "$name starting folder exists: $dir" 'menu 2 > Windows Terminal settings'
                }
                if ($p.elevate) { Write-Check $false "$name always opens as administrator" 'menu 2 > Windows Terminal settings' }
            }
        } catch { Write-Check $false 'Terminal settings could not be read (invalid JSON or comments)' 'open them in Terminal with Ctrl+Shift+,' }
    } else { Write-Check $false 'Terminal settings not found' 'menu 2 > Windows Terminal settings' }
    Write-Check (Test-Path "$env:WINDIR\Fonts\JetBrainsMonoNerdFontMono-Regular.ttf") 'Nerd Font installed for all users' 'menu 2 > JetBrainsMono Nerd Font'
    $profileDir = Get-PwshProfileDir
    if ($profileDir) {
        foreach ($f in 'Microsoft.PowerShell_profile.ps1', 'profile.ps1', 'forest.omp.json') { Write-Check (Test-Path (Join-Path $profileDir $f)) "profile file: $f" 'menu 2 > PowerShell profiles' }
        foreach ($m in 'Terminal-Icons', 'PSFzf') { Write-Check (Test-Path (Join-Path $profileDir "Modules\$m")) "module: $m" 'menu 2 > PowerShell modules' }
    }

    Write-Step 'Git, GitHub and Node'
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $pager = git config --global core.pager
        if ($pager) { Write-Check ([bool](Get-Command ($pager -split ' ')[0] -ErrorAction SilentlyContinue)) "Git pager: $pager" 'menu 2 > Apps' }
        Write-Check ([bool](git config --global user.name)) 'Git name' 'menu 2 > Git config'
        Write-Check ((git config --global user.email) -like '*@users.noreply.github.com') 'Git email: GitHub no-reply address' 'menu 2 > Git config'
    }
    if (Get-Command gh -ErrorAction SilentlyContinue) { gh auth status *> $null; Write-Check ($LASTEXITCODE -eq 0) 'GitHub CLI sign-in' 'menu 5' }
    if (Get-Command fnm -ErrorAction SilentlyContinue) { Write-Check ([bool]((fnm list 2>$null) -match 'v\d+\.')) 'Node (installed with fnm)' 'menu 2 > Node LTS' }

    Write-Host ''
    if ($script:issues) { Write-Host "  $($script:issues) item(s) need attention. Nothing was changed." -ForegroundColor Yellow }
    else { Write-Host '  Everything looks good.' -ForegroundColor Green }
}

# Order matters: later components need the apps component. Browser is first so its question comes up front.
$Components = @(
    @{ Key = 'browser';  Name = 'Main browser (choose Edge, Firefox or Dia)';          Run = ${function:Install-Browser} }
    @{ Key = 'apps';     Name = 'Apps (PowerShell 7, Terminal, VS Code, oh-my-posh, git, fzf, fnm, zoxide, gh, lazygit, delta, rg, fd, bat)'; Run = ${function:Install-Apps} }
    @{ Key = 'extras';   Name = 'Optional apps (asks: Tailscale, Bitwarden)';           Run = ${function:Install-Extras} }
    @{ Key = 'font';     Name = 'JetBrainsMono Nerd Font (system-wide)';               Run = ${function:Install-NerdFont} }
    @{ Key = 'modules';  Name = 'PowerShell modules (Terminal-Icons, PSFzf)';          Run = ${function:Install-PSModules} }
    @{ Key = 'profiles'; Name = 'PowerShell profiles + oh-my-posh theme';              Run = ${function:Install-Profiles} }
    @{ Key = 'terminal'; Name = 'Windows Terminal settings (theme, keys, quake)';      Run = ${function:Install-TerminalSettings} }
    @{ Key = 'vscode';   Name = 'VS Code terminal settings (merged, never replaced)';  Run = ${function:Install-VSCodeSettings} }
    @{ Key = 'git';      Name = 'Git config (delta, name/email)';                      Run = ${function:Install-GitConfig} }
    @{ Key = 'node';     Name = 'Node LTS via fnm';                                    Run = ${function:Install-Node} }
)

function Invoke-Components($selected) {
    $script:failed = @()
    foreach ($c in $selected) { & $c.Run }
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor DarkGray
    if ($script:failed.Count) { Write-Host "  Finished with problems: $($script:failed -join ', ')" -ForegroundColor Yellow }
    else { Write-Host '  All done.' -ForegroundColor Green }
    Write-Host @'

  Next steps:
    1. Close ALL Windows Terminal windows (check Task Manager) and reopen it.
    2. Use menu option 5 to sign in and turn on sync.
    3. Reload VS Code if it was open.
'@
}

function Export-Configs {
    Write-Step "Saving this PC's configs to $ConfigDir"
    $profileDir = Get-PwshProfileDir
    New-Item -ItemType Directory -Force $ConfigDir | Out-Null
    foreach ($f in 'Microsoft.PowerShell_profile.ps1', 'profile.ps1', 'forest.omp.json') {
        $src = if ($profileDir) { Join-Path $profileDir $f } else { $null }
        if ($src -and (Test-Path $src)) { Copy-Item $src $ConfigDir -Force; Write-Ok $f }
        else { Write-Warn2 "missing: $f" }
    }
    if (Test-Path $TerminalSettings) {
        $json = Remove-StartingDirectory ([IO.File]::ReadAllText($TerminalSettings))
        [IO.File]::WriteAllText((Join-Path $ConfigDir 'windows-terminal-settings.json'), $json, (New-Object System.Text.UTF8Encoding($false)))
        Write-Ok 'windows-terminal-settings.json (without starting folders)'
    }
    if (Test-Path $VSCodeSettings) {
        $lines = [IO.File]::ReadAllLines($VSCodeSettings) | Where-Object { $_ -match '^\s*"terminal\.integrated\.[^"]+"\s*:.*,?\s*$' }
        [IO.File]::WriteAllLines((Join-Path $ConfigDir 'vscode-terminal-settings.jsonc'), [string[]]$lines)
        Write-Ok "vscode-terminal-settings.jsonc ($(@($lines).Count) terminal.integrated.* keys)"
    }
    if (Test-Path (Join-Path $PSScriptRoot '.git')) {
        Write-Host "`n    Now push it:  cd `"$PSScriptRoot`"; git add -A; git commit -m `"Update configs`"; git push" -ForegroundColor Gray
    } else {
        Write-Warn2 'This folder is not a git clone (probably a temporary download), so these copies will not reach GitHub.'
        Write-Warn2 'Run Export from your cloned repo instead.'
    }
}

# ============================================================== menu
function Show-Header {
    Clear-Host
    Write-Host ''
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
    Write-Host '           Terminal Setup  -  Windows web-dev terminal' -ForegroundColor Cyan
    Write-Host "           $RepoUrl" -ForegroundColor DarkGray
    Write-Host '  ============================================================' -ForegroundColor DarkCyan
    Write-Host ''
}

function Wait-Key {
    Write-Host ''
    Write-Host '  Press any key to return to the menu...' -ForegroundColor DarkGray
    [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
}

# ---- checkbox list, shared by the component and developer tools menus
function Test-MenuConsole { return $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected }
function Read-MenuKey { return [Console]::ReadKey($true).Key }

# Items need Key and Name; Group is optional. Returns the chosen keys, or nothing if cancelled.
function Select-Items($title, $items, [switch]$AllOn) {
    $on = @{}
    foreach ($item in $items) { $on[$item.Key] = [bool]$AllOn }
    if (-not (Test-MenuConsole)) { return Select-ByNumber $title $items $on }

    # rows = group headings plus items, so long lists can scroll
    $rows = @(); $rowOf = @(); $group = ''
    for ($i = 0; $i -lt $items.Count; $i++) {
        if ($items[$i].Group -and $items[$i].Group -ne $group) { $group = $items[$i].Group; $rows += @{ Text = $group; Item = -1 } }
        $rowOf += $rows.Count
        $rows += @{ Text = $items[$i].Name; Item = $i }
    }
    $current = 0; $top = 0; $size = ''; $note = ''
    try { [Console]::CursorVisible = $false } catch { }
    try {
        while ($true) {
            $width = [Console]::WindowWidth - 1
            $height = [Console]::WindowHeight
            if ($size -ne "$width x $height") {
                $size = "$width x $height"
                Show-Header
                Write-Host "  $title" -ForegroundColor White
                Write-Host '  Up/Down move   Space check/uncheck   A all   N none   Enter install   Esc back'.PadRight($width).Substring(0, $width) -ForegroundColor DarkGray
                $listTop = [Console]::CursorTop
            }
            $view = [Math]::Max(3, [Math]::Min($rows.Count, $height - $listTop - 3))
            $first = $rowOf[$current]
            if ($first -gt 0 -and $rows[$first - 1].Item -lt 0) { $first-- }   # keep the group heading visible
            if ($first -lt $top) { $top = $first }
            if ($rowOf[$current] -ge $top + $view) { $top = $rowOf[$current] - $view + 1 }
            $top = [Math]::Max(0, [Math]::Min($top, $rows.Count - $view))

            [Console]::SetCursorPosition(0, $listTop)
            for ($line = $top; $line -lt $top + $view; $line++) {
                $row = $rows[$line]
                if ($row.Item -lt 0) { $text = "   $($row.Text)"; $color = 'Cyan' }
                else {
                    $checked = $on[$items[$row.Item].Key]
                    $pointer = if ($row.Item -eq $current) { '>' } else { ' ' }
                    $mark = if ($checked) { '[x]' } else { '[ ]' }
                    $text = "  $pointer $mark $($row.Text)"
                    $color = if ($row.Item -eq $current) { 'White' } elseif ($checked) { 'Green' } else { 'Gray' }
                }
                Write-Host $text.PadRight($width).Substring(0, $width) -ForegroundColor $color
            }
            $count = @($items | Where-Object { $on[$_.Key] }).Count
            $more = if ($rows.Count -gt $view) { "   (scroll for more: $($current + 1) of $($items.Count))" } else { '' }
            Write-Host "  $count selected$more   $note".PadRight($width).Substring(0, $width) -ForegroundColor Yellow -NoNewline
            $note = ''

            switch ("$(Read-MenuKey)") {
                'UpArrow'   { $current = ($current + $items.Count - 1) % $items.Count }
                'DownArrow' { $current = ($current + 1) % $items.Count }
                'Home'      { $current = 0 }
                'End'       { $current = $items.Count - 1 }
                'Spacebar'  { $k = $items[$current].Key; $on[$k] = -not $on[$k] }
                'A'         { foreach ($item in $items) { $on[$item.Key] = $true } }
                'N'         { foreach ($item in $items) { $on[$item.Key] = $false } }
                'Escape'    { return }
                'Enter'     {
                    if ($count) { return @($items | Where-Object { $on[$_.Key] } | ForEach-Object { $_.Key }) }
                    $note = 'Nothing selected: press Space to check an item'
                }
            }
        }
    } finally { try { [Console]::CursorVisible = $true } catch { }; Write-Host '' }
}

# Fallback for hosts without arrow-key support, such as PowerShell ISE.
function Select-ByNumber($title, $items, $on) {
    while ($true) {
        Show-Header
        Write-Host "  $title  (type numbers to check/uncheck, e.g. 1 4)`n" -ForegroundColor White
        for ($i = 0; $i -lt $items.Count; $i++) {
            $mark = if ($on[$items[$i].Key]) { '[x]' } else { '[ ]' }
            Write-Host ("  {0,2}  {1} {2}" -f ($i + 1), $mark, $items[$i].Name)
        }
        Write-Host "`n   [A] All   [N] None   [I] Install selected   [0] Back`n" -ForegroundColor Cyan
        $choice = (Read-Host '  Choice').Trim()
        if ($choice -eq '0') { return }
        if ($choice -eq 'a' -or $choice -eq 'n') { foreach ($item in $items) { $on[$item.Key] = $choice -eq 'a' }; continue }
        if ($choice -eq 'i') {
            $keys = @($items | Where-Object { $on[$_.Key] } | ForEach-Object { $_.Key })
            if ($keys.Count) { return $keys }
            continue
        }
        foreach ($n in ($choice -split '[\s,]+')) {
            if ($n -match '^\d{1,2}$' -and [int]$n -ge 1 -and [int]$n -le $items.Count) { $k = $items[[int]$n - 1].Key; $on[$k] = -not $on[$k] }
        }
    }
}

function Show-ComponentPicker {
    $keys = Select-Items 'Choose components' $Components -AllOn
    if (-not $keys) { return }
    Show-Header; Invoke-Components @($Components | Where-Object { $keys -contains $_.Key }); Wait-Key
}

function Show-Menu {
    while ($true) {
        Show-Header
        Write-Host '   [1] Install everything' -ForegroundColor White
        Write-Host '   [2] Choose components' -ForegroundColor White
        Write-Host "   [3] Save this PC's configs (export to config folder)" -ForegroundColor White
        Write-Host '   [4] Open the GitHub page' -ForegroundColor White
        Write-Host '   [5] Accounts and sync (opens each app so you can sign in)' -ForegroundColor White
        Write-Host '   [6] Health check (changes nothing)' -ForegroundColor White
        Write-Host '   [7] Repair PATH (asks before each change)' -ForegroundColor White
        Write-Host '   [8] Developer tools (Docker, WSL, languages, databases...)' -ForegroundColor White
        Write-Host '   [0] Exit' -ForegroundColor White
        Write-Host ''
        Write-Host '  ------------------------------------------------------------' -ForegroundColor DarkGray
        Write-Host '   Safe to re-run: installed apps are skipped, replaced' -ForegroundColor DarkGray
        Write-Host '   configs are backed up with a timestamp.' -ForegroundColor DarkGray
        Write-Host ''
        switch ((Read-Host '  Choose a menu option [1,2,3,4,5,6,7,8,0]').Trim()) {
            '1' { Show-Header; Invoke-Components $Components; Wait-Key }
            '2' { Show-ComponentPicker }
            '3' { Show-Header; Export-Configs; Wait-Key }
            '4' { Start-Process $RepoUrl }
            '5' { Show-Header; Show-SyncGuide; Wait-Key }
            '6' { Show-Header; Show-Health; Wait-Key }
            '7' { Show-Header; Repair-Path; Wait-Key }
            '8' { Show-DevPicker }
            '0' { return }
        }
    }
}

# ============================================================== entry
if ($RepairPath) { Repair-Path $RepairPath; Wait-Key; return }
if ($Check)    { Show-Health; return }
if ($Export)   { Export-Configs; return }
if ($All)      { Invoke-Components $Components }
if ($Dev) {
    $keys = @($Dev -split '[\s,]+' | Where-Object { $_ })
    $unknown = @($keys | Where-Object { @($DevTools | ForEach-Object { $_.Key }) -notcontains $_ })
    if ($unknown.Count) { Write-Warn2 "Unknown developer tools: $($unknown -join ', '). Choose from: $(@($DevTools | ForEach-Object { $_.Key }) -join ', ')" }
    else { $script:failed = @(); Install-DevTools $keys }
}
if ($All -or $Dev) { return }
Show-Menu
