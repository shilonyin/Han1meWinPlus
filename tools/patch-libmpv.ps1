#requires -Version 5.1
<#
.SYNOPSIS
    构建后把 Windows 版 libmpv-2.dll 换成带完整 FFmpeg 音频滤镜的版本。

.DESCRIPTION
    media_kit 自带的精简版 libmpv（约 29MB）裁掉了 aresample / aformat /
    speechnorm / dynaudnorm，lavfi 音频链一配置就失败并被 mpv 静默丢弃，
    「对白增强」开关看起来开了却没有任何声音变化。

    仓库内 windows\vendor\libmpv-2.dll 是「未压缩」完整版 libmpv（约 101MB）。
    必须是未压缩版：曾用 UPX --best --lzma 压到约 29MB 随仓库分发过，结果
    运行时 UPX 自解压会破坏内存，导致进程随机在 flutter_windows.dll 里以
    0xc0000005 / 0xc000041d 崩溃（崩溃线程栈里 UIAutomationCore.DLL 与
    libmpv-2.dll 同时在场，重启后 30-40 秒必崩）。实测换回未压缩版后同样的
    压力测试跑 4 分钟以上零崩溃，所以本脚本**拒绝任何 UPX 压缩版**。

    来源优先级：-DllPath > 仓库 vendor > 本机缓存 > Weebox 安装目录。

    本脚本在 flutter build windows 之后运行，把 DLL 复制到两处：
      - build\windows\x64\libmpv\             CMake 后续构建的复制源，保证重建不回退
      - build\windows\x64\runner\Release\     当前发布产物

.EXAMPLE
    flutter build windows --release --no-pub
    & .\tools\patch-libmpv.ps1

.EXAMPLE
    & .\tools\patch-libmpv.ps1 -DllPath 'D:\full\libmpv-2.dll' -DryRun
#>
param(
    [string]$DllPath,
    [string]$BuildDir = 'build\windows\x64',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$MinFullSize = 50MB       # 未压缩完整版约 101MB；小于此值一律视为精简版或 UPX 压缩版
$CachePath = Join-Path $env:LOCALAPPDATA 'Han1meWinPlus\libmpv-2.dll'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BuildFull = if ([System.IO.Path]::IsPathRooted($BuildDir)) { $BuildDir } else { Join-Path $RepoRoot $BuildDir }

$candidates = New-Object System.Collections.Generic.List[string]
if ($DllPath) { $candidates.Add($DllPath) }
$candidates.Add((Join-Path $RepoRoot 'windows\vendor\libmpv-2.dll'))
$candidates.Add($CachePath)
$candidates.Add('D:\Program Files (x86)\Weebox\lib\libmpv-2.dll')
$candidates.Add('C:\Program Files (x86)\Weebox\lib\libmpv-2.dll')
$candidates.Add('C:\Program Files\Weebox\lib\libmpv-2.dll')

# 只接受未压缩完整版：体积达标 + 滤镜名以明文存在。
# UPX 压缩版一律拒绝（见文件头：它会在运行时自解压并破坏内存，导致原生崩溃）。
function Test-FullLibmpv([string]$path) {
    $item = Get-Item -LiteralPath $path
    if ($item.Length -lt $MinFullSize) { return $false }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $text = [System.Text.Encoding]::ASCII.GetString($bytes)
    if ($text.Contains('UPX0') -and $text.Contains('UPX1')) { return $false }
    return $text.Contains('speechnorm') -and $text.Contains('aresample')
}

$source = $null
foreach ($candidate in $candidates) {
    if (-not $candidate -or -not (Test-Path -LiteralPath $candidate)) { continue }
    if (Test-FullLibmpv $candidate) {
        $source = (Resolve-Path -LiteralPath $candidate).Path
        break
    }
    $size = (Get-Item -LiteralPath $candidate).Length
    Write-Warning "跳过精简版或无效 DLL：$candidate（$size 字节）"
}
if (-not $source) {
    throw @'
找不到可用的 libmpv-2.dll。需要「未压缩」完整版（约 101MB，含 speechnorm/aresample）。
可以用 -DllPath 指定，或安装 Weebox 后从它的 lib 目录取；UPX 压缩版会被拒绝。
'@
}
$sourceSize = (Get-Item -LiteralPath $source).Length

$targets = @(
    (Join-Path $BuildFull 'libmpv\libmpv-2.dll'),
    (Join-Path $BuildFull 'runner\Release\libmpv-2.dll')
)
$errors = @()
foreach ($target in $targets) {
    $dir = Split-Path -Parent $target
    if (-not (Test-Path -LiteralPath $dir)) {
        if ($DryRun) { Write-Host "[DryRun] 将创建目录 $dir" }
        else { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    }
    $oldSize = if (Test-Path -LiteralPath $target) { (Get-Item -LiteralPath $target).Length } else { 0 }
    if ($oldSize -gt 0 -and $oldSize -lt $MinFullSize -and -not (Test-Path -LiteralPath "$target.bak")) {
        if ($DryRun) { Write-Host "[DryRun] 将备份 $target -> $target.bak" }
        else { Copy-Item -LiteralPath $target -Destination "$target.bak" }
    }
    if ($DryRun) {
        Write-Host "[DryRun] 将替换 $target（$oldSize -> $sourceSize 字节）"
        continue
    }
    try {
        Copy-Item -LiteralPath $source -Destination $target -Force
        $newSize = (Get-Item -LiteralPath $target).Length
        Write-Host ("已替换 {0}：{1} -> {2} 字节" -f $target, $oldSize, $newSize)
    } catch {
        $errors += "无法替换 $target：$($_.Exception.Message)（先关闭 han1me_win_plus.exe 再重试）"
    }
}

if (-not $DryRun -and $source -ne $CachePath -and $errors.Count -eq 0) {
    $cacheDir = Split-Path -Parent $CachePath
    if (-not (Test-Path -LiteralPath $cacheDir)) { New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null }
    Copy-Item -LiteralPath $source -Destination $CachePath -Force
    Write-Host "已缓存到 $CachePath"
}

if ($errors.Count -gt 0) {
    $errors | ForEach-Object { Write-Error $_ }
    exit 1
}
if ($DryRun) { Write-Host "DryRun 完成：来源 $source（$sourceSize 字节）" }
else { Write-Host "完成：libmpv-2.dll 已写入构建目录，来源 $source" }
