param([switch]$Revert, [switch]$Kill, [string]$UserDataDir)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$Browsers = @(
    @{ Name = 'Яндекс Браузер'; Procs = @('browser'); Path = (Join-Path $env:LOCALAPPDATA 'Yandex\YandexBrowser\User Data') },
    @{ Name = 'Google Chrome';  Procs = @('chrome');  Path = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data') },
    @{ Name = 'Chromium';       Procs = @('chrome');  Path = (Join-Path $env:LOCALAPPDATA 'Chromium\User Data') },
    @{ Name = 'Microsoft Edge'; Procs = @('msedge');  Path = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') },
    @{ Name = 'Brave';          Procs = @('brave');   Path = (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data') },
    @{ Name = 'Vivaldi';        Procs = @('vivaldi'); Path = (Join-Path $env:LOCALAPPDATA 'Vivaldi\User Data') },
    @{ Name = 'Opera';          Procs = @('opera');   Path = (Join-Path $env:APPDATA 'Opera Software\Opera Stable') },
    @{ Name = 'Opera GX';       Procs = @('opera');   Path = (Join-Path $env:APPDATA 'Opera Software\Opera GX Stable') }
)

# --- минимальный разбор JSON по тексту (без пересборки файла, чтобы не трогать чужие ключи) ---

function Find-ObjectEnd([string]$s, [int]$openIdx) {
    $depth = 0; $inStr = $false; $esc = $false
    for ($i = $openIdx; $i -lt $s.Length; $i++) {
        $c = $s[$i]
        if ($inStr) {
            if ($esc) { $esc = $false }
            elseif ($c -eq '\') { $esc = $true }
            elseif ($c -eq '"') { $inStr = $false }
            continue
        }
        if ($c -eq '"') { $inStr = $true; continue }
        if ($c -eq '{' -or $c -eq '[') { $depth++ }
        elseif ($c -eq '}' -or $c -eq ']') { $depth--; if ($depth -eq 0) { return $i } }
    }
    return -1
}

function Find-ValueEnd([string]$s, [int]$vs, [int]$end) {
    $c = $s[$vs]
    if ($c -eq '"') {
        $j = $vs + 1; $esc = $false
        while ($j -le $end) {
            $ch = $s[$j]
            if ($esc) { $esc = $false }
            elseif ($ch -eq '\') { $esc = $true }
            elseif ($ch -eq '"') { return $j + 1 }
            $j++
        }
        return -1
    }
    if ($c -eq '{' -or $c -eq '[') {
        $e = Find-ObjectEnd $s $vs
        if ($e -lt 0) { return -1 }
        return $e + 1
    }
    $j = $vs
    while ($j -le $end) {
        $ch = $s[$j]
        if ($ch -eq ',' -or $ch -eq '}' -or $ch -eq ']' -or [char]::IsWhiteSpace($ch)) { return $j }
        $j++
    }
    return $j
}

# Возвращает описание свойства $name на верхнем уровне объекта [start..end] или $null.
function Find-Prop([string]$s, [int]$start, [int]$end, [string]$name) {
    $i = $start + 1
    $depth = 0
    while ($i -lt $end) {
        $c = $s[$i]
        if ($c -eq '"') {
            $j = $i + 1; $esc = $false
            while ($j -lt $end) {
                $ch = $s[$j]
                if ($esc) { $esc = $false }
                elseif ($ch -eq '\') { $esc = $true }
                elseif ($ch -eq '"') { break }
                $j++
            }
            $strEnd = $j
            $k = $strEnd + 1
            while ($k -lt $end -and [char]::IsWhiteSpace($s[$k])) { $k++ }
            if ($depth -eq 0 -and $k -le $end -and $s[$k] -eq ':') {
                $keyName = $s.Substring($i, $strEnd - $i + 1).Trim('"')
                if ($keyName -eq $name) {
                    $vs = $k + 1
                    while ($vs -lt $end -and [char]::IsWhiteSpace($s[$vs])) { $vs++ }
                    $ve = Find-ValueEnd $s $vs $end
                    $pb = $i - 1
                    while ($pb -gt $start -and [char]::IsWhiteSpace($s[$pb])) { $pb-- }
                    $commaBefore = ($s[$pb] -eq ',')
                    $pa = $ve
                    while ($pa -le $end -and [char]::IsWhiteSpace($s[$pa])) { $pa++ }
                    $commaAfter = -1
                    if ($pa -le $end -and $s[$pa] -eq ',') { $commaAfter = $pa }
                    return @{ KeyStart = $i; ValueStart = $vs; ValueEnd = $ve; CommaBefore = $commaBefore; CommaAfterIdx = $commaAfter }
                }
                $i = $strEnd + 1
                continue
            }
            $i = $strEnd + 1
            continue
        }
        if ($c -eq '{' -or $c -eq '[') { $depth++; $i++; continue }
        if ($c -eq '}' -or $c -eq ']') { $depth--; $i++; continue }
        $i++
    }
    return $null
}

function Remove-Found([string]$s, $f) {
    $ks = $f.KeyStart
    $ve = $f.ValueEnd
    if ($f.CommaAfterIdx -ge 0) {
        $cut = $f.CommaAfterIdx + 1
        while ($cut -lt $s.Length -and [char]::IsWhiteSpace($s[$cut])) { $cut++ }
        return $s.Substring(0, $ks) + $s.Substring($cut)
    }
    if ($f.CommaBefore) {
        $pb = $ks - 1
        while ($pb -gt 0 -and [char]::IsWhiteSpace($s[$pb])) { $pb-- }
        return $s.Substring(0, $pb) + $s.Substring($ve)
    }
    return $s.Substring(0, $ks) + $s.Substring($ve)
}

function Test-BrowserRunning($procs) {
    foreach ($pn in $procs) {
        $list = @(Get-Process -Name $pn -ErrorAction SilentlyContinue)
        if ($list.Count -gt 0) { return $true }
    }
    return $false
}

function Get-ProfileDirs([string]$root) {
    $res = New-Object 'System.Collections.Generic.List[string]'
    if (Test-Path -LiteralPath (Join-Path $root 'Preferences')) { $res.Add($root) }
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'Preferences')) { $res.Add($d.FullName) }
    }
    return $res.ToArray()
}

function Process-JsonFile([string]$path, [bool]$revert, [string]$label) {
    if (-not (Test-Path -LiteralPath $path)) {
        if (-not $revert) { Write-Host ('  [!] файл не найден: ' + $label) }
        return
    }
    try {
        $text = [System.IO.File]::ReadAllText($path, $Utf8NoBom)
        $open = $text.IndexOf('{')
        if ($open -lt 0) { throw 'не JSON-объект' }
        $close = Find-ObjectEnd $text $open
        if ($close -lt 0) { throw 'повреждённый JSON' }
        $ssl = Find-Prop $text $open $close 'ssl'

        if ($revert) {
            if (-not $ssl -or $text[$ssl.ValueStart] -ne '{') { Write-Host ('  [=] нечего откатывать: ' + $label); return }
            $sslEnd = Find-ObjectEnd $text $ssl.ValueStart
            $ech = Find-Prop $text $ssl.ValueStart $sslEnd 'ech_enabled'
            if (-not $ech) { Write-Host ('  [=] нечего откатывать: ' + $label); return }
            $new = Remove-Found $text $ech
            $close2 = Find-ObjectEnd $new $open
            $ssl2 = Find-Prop $new $open $close2 'ssl'
            if ($ssl2 -and $new[$ssl2.ValueStart] -eq '{') {
                $ssl2End = Find-ObjectEnd $new $ssl2.ValueStart
                $inner = $new.Substring($ssl2.ValueStart + 1, $ssl2End - $ssl2.ValueStart - 1)
                if ($inner.Trim().Length -eq 0) { $new = Remove-Found $new $ssl2 }
            }
            $status = 'ssl.ech_enabled удалён'
        } else {
            if (-not $ssl) {
                $ins = '"ssl":{"ech_enabled":false}'
                $p = $open + 1
                while ($p -lt $text.Length -and [char]::IsWhiteSpace($text[$p])) { $p++ }
                if ($p -lt $text.Length -and $text[$p] -ne '}') { $ins += ',' }
                $new = $text.Substring(0, $open + 1) + $ins + $text.Substring($open + 1)
                $status = 'добавлен ssl.ech_enabled=false'
            } elseif ($text[$ssl.ValueStart] -ne '{') {
                throw 'поле ssl имеет неожиданный тип'
            } else {
                $sslEnd = Find-ObjectEnd $text $ssl.ValueStart
                $ech = Find-Prop $text $ssl.ValueStart $sslEnd 'ech_enabled'
                if ($ech) {
                    $val = $text.Substring($ech.ValueStart, $ech.ValueEnd - $ech.ValueStart)
                    if ($val -eq 'false') { Write-Host ('  [=] уже отключено: ' + $label); return }
                    $new = $text.Substring(0, $ech.ValueStart) + 'false' + $text.Substring($ech.ValueEnd)
                    $status = 'ssl.ech_enabled=false'
                } else {
                    $p = $ssl.ValueStart + 1
                    while ($p -lt $text.Length -and [char]::IsWhiteSpace($text[$p])) { $p++ }
                    $ins = '"ech_enabled":false'
                    if ($p -lt $text.Length -and $text[$p] -ne '}') { $ins += ',' }
                    $new = $text.Substring(0, $ssl.ValueStart + 1) + $ins + $text.Substring($ssl.ValueStart + 1)
                    $status = 'добавлен ssl.ech_enabled=false'
                }
            }
        }

        if ($new -eq $text) { Write-Host ('  [=] без изменений: ' + $label); return }
        try { $null = $new | ConvertFrom-Json } catch { throw 'результат не прошёл проверку JSON' }

        $bak = $path + '.bak_echfix_' + (Get-Date -Format 'yyyyMMdd-HHmmss')
        Copy-Item -LiteralPath $path -Destination $bak -Force
        [System.IO.File]::WriteAllText($path, $new, $Utf8NoBom)
        Write-Host ('  [+] обновлён: ' + $label + ' (' + $status + ', бэкап: ' + (Split-Path -Leaf $bak) + ')')
    } catch {
        Write-Host ('  [!] ошибка, файл не изменён: ' + $label + ' — ' + $_.Exception.Message)
    }
}

Write-Host ''
Write-Host ' Chromium ECH fix (Яндекс Браузер, Chrome, Edge, ...) — https://poe2db.tw/ без VPN'
Write-Host ' -------------------------------------------------------------------------------'

if ($UserDataDir) {
    $targets = @(@{ Name = 'Профиль'; Procs = @(); Path = $UserDataDir })
} else {
    $targets = $Browsers
}

$foundAny = $false
$skipped = $false
foreach ($b in $targets) {
    if (-not (Test-Path -LiteralPath $b.Path)) { continue }
    $foundAny = $true
    Write-Host ''
    Write-Host (' ' + $b.Name + ': ' + $b.Path)

    if (-not $UserDataDir -and $b.Procs.Count -gt 0 -and (Test-BrowserRunning $b.Procs)) {
        if ($Kill) {
            Write-Host '  Закрываю запущенный браузер (-Kill)...'
            foreach ($pn in $b.Procs) { & taskkill.exe /F /T /IM ($pn + '.exe') 2>$null | Out-Null }
            Start-Sleep -Milliseconds 2000
        } else {
            Write-Host '  [!] браузер запущен — закрой его полностью и запусти скрипт снова (или запусти с -Kill).'
            $skipped = $true
            continue
        }
    }

    Process-JsonFile (Join-Path $b.Path 'Local State') $Revert 'Local State'
    foreach ($pd in @(Get-ProfileDirs $b.Path)) {
        if ($pd -eq $b.Path) { $label = 'Preferences' } else { $label = (Split-Path -Leaf $pd) + '\Preferences' }
        Process-JsonFile (Join-Path $pd 'Preferences') $Revert $label
    }
}

Write-Host ''
if (-not $foundAny) {
    Write-Host ' Не найдены профили Chromium-браузеров (Яндекс Браузер, Chrome, Edge, Brave, Vivaldi, Opera).'
    exit 1
}
if ($skipped) {
    Write-Host ' [!] Не все браузеры обработаны: закрой отмеченные браузеры и запусти скрипт снова.'
}
if ($Revert) {
    Write-Host ' Готово. Полностью перезапусти браузер.'
} else {
    Write-Host ' Готово. Полностью перезапусти браузер и открой https://poe2db.tw/'
}
