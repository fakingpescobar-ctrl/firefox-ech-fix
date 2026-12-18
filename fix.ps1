param([switch]$Revert)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$PrefName = 'network.dns.echconfig.enabled'
$Begin = '// ECH-FIX-BEGIN'
$End   = '// ECH-FIX-END'
$Block = @(
    $Begin
    '// Disable Encrypted ClientHello configs: local DPI drops real-ECH ClientHello,'
    '// Firefox hangs ~19s then fails (PR_END_OF_FILE_ERROR). See README.'
    ('user_pref("{0}", false);' -f $PrefName)
    $End
) -join "`r`n"

$ProfilesDir = Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles'
$IniPath     = Join-Path $env:APPDATA 'Mozilla\Firefox\profiles.ini'
$PrefRegex   = 'user_pref\(\s*"' + [regex]::Escape($PrefName) + '"\s*,\s*false\s*\)'
$Utf8NoBom   = New-Object System.Text.UTF8Encoding($false)

function Get-FirefoxProfiles {
    $res = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath $IniPath) {
        $sections = @{}
        $cur = $null
        foreach ($raw in [System.IO.File]::ReadAllLines($IniPath)) {
            $line = $raw.Trim()
            if ($line -match '^\[(.+)\]$') { $cur = $Matches[1]; $sections[$cur] = @{}; continue }
            if ($cur -and $line -match '^([^=]+)=(.*)$') { $sections[$cur][$Matches[1].Trim()] = $Matches[2].Trim() }
        }
        foreach ($k in @($sections.Keys)) {
            $s = $sections[$k]
            if (-not $s.ContainsKey('Path')) { continue }
            $rel = $true
            if ($s.ContainsKey('IsRelative')) { $rel = ($s['IsRelative'] -ne '0') }
            if ($rel) { $full = Join-Path $ProfilesDir $s['Path'] } else { $full = $s['Path'] }
            $full = [System.IO.Path]::GetFullPath($full)
            if ((Test-Path -LiteralPath $full) -and -not $res.Contains($full)) { $res.Add($full) }
        }
    }
    if ($res.Count -eq 0 -and (Test-Path -LiteralPath $ProfilesDir)) {
        foreach ($d in @(Get-ChildItem -LiteralPath $ProfilesDir -Directory)) {
            $hasPrefs = Test-Path -LiteralPath (Join-Path $d.FullName 'prefs.js')
            $hasUser  = Test-Path -LiteralPath (Join-Path $d.FullName 'user.js')
            if ($hasPrefs -or $hasUser) { $res.Add($d.FullName) }
        }
    }
    return $res.ToArray()
}

function Remove-Block([string]$text) {
    $pat = [regex]::Escape($Begin) + '[\s\S]*?' + [regex]::Escape($End) + '(\r?\n)?'
    return [regex]::Replace($text, $pat, '')
}

function Backup-UserJs([string]$userJs) {
    if (-not (Test-Path -LiteralPath $userJs)) { return }
    $bak = $userJs + '.bak_' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item -LiteralPath $userJs -Destination $bak -Force
    Write-Host ('      бэкап: ' + (Split-Path -Leaf $bak))
}

function Install-Fix([string]$profile) {
    $userJs = Join-Path $profile 'user.js'
    $text = ''
    if (Test-Path -LiteralPath $userJs) { $text = [System.IO.File]::ReadAllText($userJs) }

    $hasBlock = $text.Contains($Begin)
    $hasPref  = [regex]::IsMatch($text, $PrefRegex)

    if ($hasBlock -and $hasPref) { Write-Host ('  [=] уже исправлено: ' + $profile); return }
    if (-not $hasBlock -and $hasPref) { Write-Host ('  [=] уже включено вручную (user.js): ' + $profile); return }

    Backup-UserJs $userJs
    if ($hasBlock) { $text = Remove-Block $text }

    $out = $text
    if ($out.Length -gt 0 -and -not $out.EndsWith("`n")) { $out += "`r`n" }
    if ($out.Length -gt 0) { $out += "`r`n" }
    $out += $Block + "`r`n"
    [System.IO.File]::WriteAllText($userJs, $out, $Utf8NoBom)
    Write-Host ('  [+] исправление добавлено: ' + $profile)
}

function Uninstall-Fix([string]$profile) {
    $userJs = Join-Path $profile 'user.js'
    if (-not (Test-Path -LiteralPath $userJs)) { Write-Host ('  [=] нет user.js — откатывать нечего: ' + $profile); return }
    $text = [System.IO.File]::ReadAllText($userJs)
    $clean = Remove-Block $text
    if ($clean -eq $text) {
        Write-Host ('  [=] блока исправления нет: ' + $profile)
        if ([regex]::IsMatch($clean, $PrefRegex)) {
            Write-Host '      настройка включена вручную — убери строку network.dns.echconfig.enabled в user.js/about:config'
        }
        return
    }
    Backup-UserJs $userJs
    if ($clean.Trim().Length -eq 0) {
        Remove-Item -LiteralPath $userJs -Force
        Write-Host ('  [-] исправление удалено (user.js состоял только из него): ' + $profile)
    } else {
        [System.IO.File]::WriteAllText($userJs, $clean, $Utf8NoBom)
        Write-Host ('  [-] блок исправления удалён из user.js: ' + $profile)
    }
    if ([regex]::IsMatch($clean, $PrefRegex)) {
        Write-Host '  [!] но network.dns.echconfig.enabled=false осталась задана вручную вне блока'
    }
}

Write-Host ''
Write-Host ' Firefox ECH fix — https://poe2db.tw/ без VPN'
Write-Host ' ------------------------------------------------'

$ff = @(Get-Process -Name firefox -ErrorAction SilentlyContinue)
if ($ff.Count -gt 0) {
    Write-Host ' [!] Firefox запущен: изменения подхватятся после полного перезапуска браузера.'
    Write-Host ''
}

$profiles = @(Get-FirefoxProfiles)
if ($profiles.Count -eq 0) {
    Write-Host (' Профили Firefox не найдены: ' + $ProfilesDir)
    Write-Host ' Установлен ли Firefox?'
    exit 1
}

foreach ($p in $profiles) {
    if ($Revert) { Uninstall-Fix $p } else { Install-Fix $p }
}

Write-Host ''
if ($Revert) {
    Write-Host ' Готово. Полностью перезапусти Firefox.'
} else {
    Write-Host ' Готово. Полностью перезапусти Firefox и открой https://poe2db.tw/'
}
