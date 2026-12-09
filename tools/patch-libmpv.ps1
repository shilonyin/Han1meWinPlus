#requires -Version 5.1
<#
.SYNOPSIS
    构建后把 Windows 版 libmpv-2.dll 换成带完整 FFmpeg 音频滤镜的版本。

.DESCRIPTION
    media_kit 自带的精简版 libmpv（约 28MB）裁掉了 aresample / aformat /
    speechnorm / dynaudnorm，lavfi 音频链一配置就失败并被 mpv 静默丢弃，
    「对白增强」开关看起来开了却没有任何声音变化。

    需要的 libmpv（约 42MB）**不再随仓库分发** —— 它是一个几十 MB 的二进制，
    每更新一次 git 就要再存一份完整副本（不压缩、不可 delta），仓库会线性膨胀。
    改从 GitHub Release 附件下载（tag `libmpv-full`），下载后按 SHA256 校验。

    来源是 myfreeer/mpv-build-lite 的 v0.42.0-239-g6a9819831 构建（mpv v0.42.0），
    **可复现**：该仓库有完整的 packages/ffmpeg.cmake + packages/mpv.cmake + CI workflow，
    DLL 内嵌构建路径 `/__w/mpv-build-lite/` 与仓库名一致。

    必须是未压缩版：曾用 UPX --best --lzma 压到约 29MB 随仓库分发过，结果
    运行时 UPX 自解压会破坏内存，导致进程随机在 flutter_windows.dll 里以
    0xc0000005 / 0xc000041d 崩溃（崩溃线程栈里 UIAutomationCore.DLL 与
    libmpv-2.dll 同时在场，重启后 30-40 秒必崩）。实测换回未压缩版后同样的
    压力测试跑 4 分钟以上零崩溃，所以本脚本**拒绝任何 UPX 压缩版**。

    来源优先级：-DllPath > 仓库 vendor（旧克隆可能还留着）> 本机缓存 > Release 下载。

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
    [switch]$DryRun,
    [switch]$NoDownload
)

$ErrorActionPreference = 'Stop'
# 体积下限：区分「含完整音频滤镜的构建」与 media_kit 自带的精简版（约 28MB）。
# 旧版用的是 50MB（当时完整版约 101MB）；换成 mpv-build-lite 的 42MB 构建后
# 必须调低，否则新 DLL 会被误判成精简版拒绝。
# UPX 压缩版另由 Test-FullLibmpv 里的 UPX0/UPX1 特征串拦掉，不靠体积。
$MinFullSize = 35MB
$CachePath = Join-Path $env:LOCALAPPDATA 'Han1meWinPlus\libmpv-2.dll'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$BuildFull = if ([System.IO.Path]::IsPathRooted($BuildDir)) { $BuildDir } else { Join-Path $RepoRoot $BuildDir }

# libmpv 的唯一权威来源：GitHub Release 附件（tag `libmpv-full`）。
# SHA256 是这个附件的指纹 —— 下载后必须一致，否则说明拿到的不是同一份构建
# （下载被截断、附件被替换、或 CDN 给了旧文件），此时宁可失败也不要打进安装包：
# 体积和滤镜名都对了、但实际是另一个 build 的话，「对白增强」可能又静默失效。
$ReleaseUrl = 'https://github.com/shilonyin/Han1meWinPlus/releases/download/libmpv-full/libmpv-2.dll'
$ExpectedSha256 = 'd7826791ab707cfd4db2f1843058e301615a2cf2f8b85a4d758255fc7fd5562b'

# 本机候选。不再列 Weebox 安装目录：实测它那份与我们要的**不是同一个构建**
# （101584384 字节，SHA256 不同），拿它顶替会让本地产物和 CI 产物行为不一致，
# 而体积/滤镜名检查都发现不了。
$candidates = New-Object System.Collections.Generic.List[string]
if ($DllPath) { $candidates.Add($DllPath) }
$candidates.Add((Join-Path $RepoRoot 'windows\vendor\libmpv-2.dll'))
$candidates.Add($CachePath)

# 只接受未压缩、且含所需音频滤镜的构建：体积达标 + 滤镜名以明文存在。
# UPX 压缩版一律拒绝（见文件头：它会在运行时自解压并破坏内存，导致原生崩溃）。
function Test-FullLibmpv([string]$path) {
    $item = Get-Item -LiteralPath $path
    if ($item.Length -lt $MinFullSize) { return $false }
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $text = [System.Text.Encoding]::ASCII.GetString($bytes)
    if ($text.Contains('UPX0') -and $text.Contains('UPX1')) { return $false }
    return $text.Contains('speechnorm') -and $text.Contains('aresample')
}

function Get-Sha256([string]$path) {
    (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# 从 Release 附件下载到缓存并校验。CI 与干净的本地克隆都走这里。
function Get-LibmpvFromRelease {
    $dir = Split-Path -Parent $CachePath
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    # 先下到临时文件：校验不过就不污染缓存，下一次运行还能重试。
    $tmp = "$CachePath.downloading"
    Write-Host "从 Release 下载 libmpv：$ReleaseUrl"
    $ProgressPreference = 'SilentlyContinue'   # 关掉进度条，CI 日志里省几十行
    Invoke-WebRequest -Uri $ReleaseUrl -OutFile $tmp -UseBasicParsing
    $actual = Get-Sha256 $tmp
    if ($actual -ne $ExpectedSha256) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw "下载的 libmpv-2.dll 校验失败。`n  期望 SHA256: $ExpectedSha256`n  实际 SHA256: $actual`n" +
              "附件可能被替换或下载不完整；到 Release 页面核对，或用 -DllPath 指定本地那份。"
    }
    Move-Item -LiteralPath $tmp -Destination $CachePath -Force
    Write-Host "下载完成并通过校验（$((Get-Item -LiteralPath $CachePath).Length) 字节）"
    return $CachePath
}

$source = $null
foreach ($candidate in $candidates) {
    if (-not $candidate -or -not (Test-Path -LiteralPath $candidate)) { continue }
    if (Test-FullLibmpv $candidate) {
        $source = (Resolve-Path -LiteralPath $candidate).Path
        $actualHash = Get-Sha256 $source
        if ($actualHash -ne $ExpectedSha256) {
            Write-Warning "使用 $candidate —— 它通过体积/滤镜检查，但 SHA256 与 Release 附件不同（$actualHash）。" +
                          "本地产物会与 CI 产物有差异；要完全一致请删掉它让脚本重新下载。"
        }
        break
    }
    $size = (Get-Item -LiteralPath $candidate).Length
    Write-Warning "跳过精简版或无效 DLL：$candidate（$size 字节）"
}
if (-not $source) {
    if ($NoDownload) {
        throw '找不到可用的 libmpv-2.dll，且指定了 -NoDownload。'
    }
    if ($DryRun) {
        Write-Host "[DryRun] 将从 Release 下载：$ReleaseUrl"
        exit 0
    }
    $source = Get-LibmpvFromRelease
    if (-not (Test-FullLibmpv $source)) {
        throw "下载的 libmpv-2.dll 通过了 SHA256 校验，但没通过体积/滤镜检查 —— 期望值与实际文件对不上。"
    }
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

# 只在来源不是缓存时补一份缓存，省掉下次重下 42MB。
# 下载路径（Get-LibmpvFromRelease）自己已经写了缓存，这里跳过它。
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
