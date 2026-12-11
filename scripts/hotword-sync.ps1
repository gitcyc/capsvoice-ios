<#
CapsVoice 热词同步（Windows，CapsWriter-Offline 2.6 电脑客户端用）
把 CapsWriter 文件夹里的 hot.txt、hot-rule.txt 与 WebDAV 增量同步（hot-server.txt 是服务端用的，不同步），规则与手机端相同：
  本机新增 = 本机 - 上次同步，本机删除 = 上次同步 - 本机
  结果 = 远端 去掉本机删除的行 + 追加本机新增的行；上传带 If-Match，冲突就重新合并
CapsWriter 会自动重新读取改过的热词文件，不用重启。

第一次：
  powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Setup
  （按提示填 CapsWriter 文件夹、WebDAV 文件夹地址、用户名和密码；密码用 Windows 加密保存，只有本机这个用户能解开）
之后：
  powershell -ExecutionPolicy Bypass -File hotword-sync.ps1            立即同步一次
  powershell -ExecutionPolicy Bypass -File hotword-sync.ps1 -Schedule  每周一上午 9 点自动同步一次（任务计划程序；电脑没开机就在下次开机后补上）
#>
param([switch]$Setup, [switch]$Schedule)

$ErrorActionPreference = 'Stop'
$cfgDir = Join-Path $env:APPDATA 'CapsVoiceSync'
$cfgFile = Join-Path $cfgDir 'config.json'
$credFile = Join-Path $cfgDir 'cred.xml'
$baseDir = Join-Path $cfgDir 'base'
$logFile = Join-Path $cfgDir 'sync.log'
$files = 'hot.txt', 'hot-rule.txt'
$utf8 = New-Object System.Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force -Path $cfgDir, $baseDir | Out-Null

function Log($s) { $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $s"; Write-Host $line; Add-Content -Path $logFile -Value $line -Encoding UTF8 }

if ($Setup) {
    $dir = Read-Host 'CapsWriter 文件夹（里面有 hot.txt 的那个，例如 D:\CapsWriter-Offline）'
    $url = Read-Host 'WebDAV 文件夹地址（Nextcloud 为 https://域名/remote.php/dav/files/用户名/文件夹/）'
    if ($url -notmatch '/remote\.php/' -and $url -match 'dir(=|%3D)([^&]*)') {
        $u = [Uri]$url; $d = [Uri]::UnescapeDataString($Matches[2]).Trim('/')
        $user = Read-Host 'Nextcloud 用户名（用来换算 WebDAV 地址）'
        $url = "https://$($u.Host)/remote.php/dav/files/$user/$d"
        Write-Host "已换算成 WebDAV 地址：$url"
    }
    if (-not $url.EndsWith('/')) { $url += '/' }
    @{ dir = $dir; url = $url } | ConvertTo-Json | Set-Content -Path $cfgFile -Encoding UTF8
    Get-Credential -Message 'WebDAV 用户名和密码' | Export-Clixml -Path $credFile
    Log '已保存设置'
}

if ($Schedule) {
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $trg = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Monday -At 9am
    $set = New-ScheduledTaskSettingsSet -StartWhenAvailable
    Register-ScheduledTask -TaskName 'CapsVoice 热词同步' -Action $act -Trigger $trg -Settings $set -Force | Out-Null
    Log '已创建计划任务：每周一上午 9 点同步一次（错过就在开机后补上）'
}

$cfg = Get-Content $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
$cred = Import-Clixml $credFile
$auth = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($cred.UserName + ':' + $cred.GetNetworkCredential().Password))

function Dav($method, $url, $body, $headers) {
    $r = [Net.HttpWebRequest]::Create($url)
    $r.Method = $method; $r.Timeout = 20000; $r.Headers['Authorization'] = $auth
    if ($headers) { foreach ($k in $headers.Keys) { $r.Headers[$k] = $headers[$k] } }
    if ($null -ne $body) {
        $b = $utf8.GetBytes($body); $r.ContentType = 'text/plain; charset=utf-8'; $r.ContentLength = $b.Length
        $s = $r.GetRequestStream(); $s.Write($b, 0, $b.Length); $s.Close()
    }
    try { $resp = $r.GetResponse() } catch [Net.WebException] { $resp = $_.Exception.Response; if (-not $resp) { throw } }
    $code = [int]$resp.StatusCode; $etag = $resp.Headers['ETag']
    $sr = New-Object IO.StreamReader($resp.GetResponseStream(), $utf8); $text = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
    return @{ code = $code; text = $text; etag = $etag }
}

function Entries($t) { @($t -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') }) }

function Merge($local, $base, $remote) {
    if ([string]::IsNullOrEmpty($remote)) { return $local }
    $L = Entries $local; $B = Entries $base
    $deleted = @($B | Where-Object { $L -cnotcontains $_ })
    $added = @($L | Where-Object { $B -cnotcontains $_ })
    $lines = [Collections.Generic.List[string]]::new()
    foreach ($x in ($remote -split "`r?`n")) { $lines.Add($x) }
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }
    $kept = [Collections.Generic.List[string]]::new()
    foreach ($x in $lines) { if ($deleted -cnotcontains $x.Trim()) { $kept.Add($x) } }
    $have = Entries ($kept -join "`n")
    foreach ($a in $added) { if ($have -cnotcontains $a) { $kept.Add($a); $have += $a } }
    return ($kept -join "`n") + "`n"
}

try {
    $null = Dav 'MKCOL' $cfg.url $null $null
    foreach ($f in $files) {
        $localPath = Join-Path $cfg.dir $f; $basePath = Join-Path $baseDir $f
        $done = $false
        for ($i = 0; $i -lt 3 -and -not $done; $i++) {
            $local = if (Test-Path $localPath) { [IO.File]::ReadAllText($localPath, $utf8) } else { '' }
            $base = if (Test-Path $basePath) { [IO.File]::ReadAllText($basePath, $utf8) } else { '' }
            $g = Dav 'GET' ($cfg.url + $f) $null $null
            if ($g.code -eq 401) { throw '用户名或密码不对（Nextcloud 开了两步验证的话，要用应用密码）' }
            $remote = if ($g.code -eq 200) { $g.text } else { $null }
            $merged = Merge $local $base $remote
            if ($remote -cne $merged) {
                $h = if ($g.etag) { @{ 'If-Match' = $g.etag } } elseif ($null -eq $remote) { @{ 'If-None-Match' = '*' } } else { $null }
                $p = Dav 'PUT' ($cfg.url + $f) $merged $h
                if ($p.code -eq 412) { continue }
                if ($p.code -lt 200 -or $p.code -ge 300) { throw "上传 $f 失败（HTTP $($p.code)）" }
            }
            if ($local -cne $merged) { [IO.File]::WriteAllText($localPath, $merged, $utf8) }
            [IO.File]::WriteAllText($basePath, $merged, $utf8)
            $plus = @(Entries $merged | Where-Object { (Entries $local) -cnotcontains $_ }).Count
            $minus = @(Entries $local | Where-Object { (Entries $merged) -cnotcontains $_ }).Count
            Log "$f 同步完成：收到 +$plus -$minus"
            $done = $true
        }
        if (-not $done) { throw "$f 多次冲突，稍后再试" }
    }
} catch { Log "同步失败：$_"; exit 1 }
