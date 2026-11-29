#requires -Version 5.1

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# 可选配置：如果 jmeter 命令尚未加入 PATH，请在此填写 JMeter 的 bin 目录。
# 示例：$JMeterBin = "C:\Tools\apache-jmeter-5.6.3\bin"
$JMeterBin = Join-Path $PSScriptRoot ".tools\apache-jmeter-5.6.3\bin"

$scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$resultFile = Join-Path $scriptDirectory "result.jtl"
$htmlReportDirectory = Join-Path $scriptDirectory "html-report"
$gcLogFile = Join-Path $scriptDirectory "gc-monitor.log"
$gcErrorLogFile = Join-Path $scriptDirectory "gc-monitor-error.log"
$jstatProcess = $null

function Resolve-JMeterExecutable {
    if (-not [string]::IsNullOrWhiteSpace($JMeterBin)) {
        $candidates = @(
            (Join-Path $JMeterBin "jmeter.bat"),
            (Join-Path $JMeterBin "jmeter.cmd"),
            (Join-Path $JMeterBin "jmeter.exe")
        )
        $configuredExecutable = $candidates |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
            Select-Object -First 1

        if ($null -eq $configuredExecutable) {
            throw "在配置的 JMeter bin 目录中未找到 jmeter 可执行文件：$JMeterBin"
        }

        return $configuredExecutable
    }

    $pathCommand = Get-Command -Name "jmeter" -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -eq $pathCommand) {
        throw "未找到 jmeter 命令。请将 JMeter bin 目录加入 PATH，或设置脚本顶部的 `$JMeterBin。"
    }

    return $pathCommand.Source
}

Push-Location $scriptDirectory
try {
    $jmeterExecutable = Resolve-JMeterExecutable

    Write-Host "正在清理上一次压测结果..." -ForegroundColor Cyan
    Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $htmlReportDirectory -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $gcLogFile -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $gcErrorLogFile -Force -ErrorAction SilentlyContinue

    $jpsCommand = Get-Command -Name "jps" -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
    $jstatCommand = Get-Command -Name "jstat" -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1

    if (($null -ne $jpsCommand) -and ($null -ne $jstatCommand)) {
        $wmsProcessLine = & $jpsCommand.Source -l 2>$null |
            Select-String -Pattern "wms-core" |
            Select-Object -First 1

        if ($null -ne $wmsProcessLine) {
            $servicePid = 0
            $pidText = ($wmsProcessLine.Line.Trim() -split "\s+", 2)[0]
            if ([int]::TryParse($pidText, [ref]$servicePid)) {
                Write-Host "已定位 wms-core PID=$servicePid，正在异步采集 GC 指标..." -ForegroundColor Cyan
                $jstatProcess = Start-Process `
                    -FilePath $jstatCommand.Source `
                    -ArgumentList @("-gcutil", $servicePid, "1000", "60") `
                    -NoNewWindow `
                    -PassThru `
                    -RedirectStandardOutput $gcLogFile `
                    -RedirectStandardError $gcErrorLogFile
            }
            else {
                "无法从 jps 输出解析 wms-core PID：$($wmsProcessLine.Line)" |
                    Set-Content -LiteralPath $gcLogFile -Encoding UTF8
                Write-Warning "发现 wms-core，但无法解析 PID；已跳过 GC 监控。"
            }
        }
        else {
            "jps -l 未发现命令行中包含 wms-core 的 Java 进程，未启动 jstat。" |
                Set-Content -LiteralPath $gcLogFile -Encoding UTF8
            Write-Warning "未找到 wms-core Java 进程；将继续执行压测，但不会采集 GC 指标。"
        }
    }
    else {
        "未找到 jps 或 jstat 命令。请安装 JDK 并将其 bin 目录加入 PATH。" |
            Set-Content -LiteralPath $gcLogFile -Encoding UTF8
        Write-Warning "未找到 jps/jstat；将继续执行压测，但不会采集 GC 指标。"
    }

    Write-Host "开始执行 JMeter 非 GUI 压测..." -ForegroundColor Cyan
    & $jmeterExecutable -n -t ".\wms-benchmark.jmx" -l ".\result.jtl" -e -o ".\html-report"
    $jmeterExitCode = $LASTEXITCODE

    if ($null -ne $jstatProcess) {
        $jstatProcess.WaitForExit()
    }

    if ($jmeterExitCode -ne 0) {
        throw "JMeter 压测失败，退出码：$jmeterExitCode"
    }

    Write-Host "压测结束！请打开 html-report/index.html 查看 Throughput 与 P99 延迟，并查看 gc-monitor.log 检查 FGC 次数。" `
        -ForegroundColor Green -BackgroundColor Black
}
finally {
    Pop-Location
}