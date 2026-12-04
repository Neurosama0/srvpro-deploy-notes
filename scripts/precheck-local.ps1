# =============================================================================
#  部署前本地备料校验
#
#  用途：上传到服务器之前，确认本地那几个「安装包 / 脚本包 / 卡表」没被改坏。
#  清单格式（scripts/manifest.txt，每行一条，可用 # 注释）：
#
#       <md5>  <期望字节数>  <文件路径>
#
#  用法：
#      powershell -ExecutionPolicy Bypass -File precheck-local.ps1
#      powershell -ExecutionPolicy Bypass -File precheck-local.ps1 -Manifest .\manifest.txt
#
#  兼容 Windows PowerShell 5.1（不使用 && 与三元表达式）
#  只读：仅计算哈希，不修改任何文件
# =============================================================================

[CmdletBinding()]
param(
    [string]$Manifest = (Join-Path $PSScriptRoot 'manifest.txt')
)

$ErrorActionPreference = 'Continue'

if (-not (Test-Path -LiteralPath $Manifest)) {
    Write-Output ('找不到清单文件: ' + $Manifest)
    Write-Output '先复制 manifest.example.txt 为 manifest.txt，再填入你自己的哈希。'
    exit 2
}

$lines = [System.IO.File]::ReadAllLines((Resolve-Path -LiteralPath $Manifest).Path, [System.Text.Encoding]::UTF8)
$pass = 0
$fail = 0
$skip = 0

Write-Output ''
Write-Output '部署前本地备料校验'
Write-Output ('清单: ' + (Resolve-Path -LiteralPath $Manifest).Path)
Write-Output ('时间: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Write-Output ''

foreach ($raw in $lines) {
    $line = $raw.Trim()
    if ($line -eq '' -or $line.StartsWith('#')) { continue }

    $parts = $line -split '\s+', 3
    if ($parts.Count -lt 3) {
        Write-Output ('  SKIP  格式不对（需要 md5、大小、路径三段）: ' + $line)
        $skip = $skip + 1
        continue
    }

    $wantMd5 = $parts[0].ToLower()
    $wantSize = 0
    if (-not [int]::TryParse($parts[1], [ref]$wantSize)) {
        Write-Output ('  SKIP  大小不是数字: ' + $line)
        $skip = $skip + 1
        continue
    }
    $path = $parts[2]

    if (-not (Test-Path -LiteralPath $path)) {
        Write-Output ('  FAIL  文件不存在: ' + $path)
        $fail = $fail + 1
        continue
    }

    $f = Get-Item -LiteralPath $path
    $gotMd5 = (Get-FileHash -LiteralPath $path -Algorithm MD5).Hash.ToLower()
    $sizeOk = ($f.Length -eq $wantSize)
    $hashOk = ($gotMd5 -eq $wantMd5)

    if ($sizeOk -and $hashOk) {
        Write-Output ('  PASS  ' + $f.Name + '  ' + $f.Length + ' B  md5 ' + $gotMd5)
        $pass = $pass + 1
    }
    else {
        Write-Output ('  FAIL  ' + $f.Name)
        if (-not $sizeOk) { Write-Output ('          大小 ' + $f.Length + ' != 期望 ' + $wantSize) }
        if (-not $hashOk) { Write-Output ('          md5  ' + $gotMd5 + ' != 期望 ' + $wantMd5) }
        $fail = $fail + 1
    }
}

Write-Output ''
Write-Output ('---- 结果: PASS ' + $pass + '  FAIL ' + $fail + '  SKIP ' + $skip + ' ----')

if ($fail -eq 0) {
    Write-Output '备料齐全，可以上传部署。'
    exit 0
}
else {
    Write-Output '有文件缺失或被改动：核对原件，别拿坏文件去部署。'
    exit 1
}
