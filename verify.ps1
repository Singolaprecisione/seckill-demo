# ============================================================
#  Seckill Intelligence Platform - Verification Script
#  Usage: Right-click -> Run with PowerShell  or  .\verify.ps1
# ============================================================

$ErrorActionPreference = "SilentlyContinue"

function Test-Port {
    param([string]$HostName, [int]$Port, [string]$Name)
    $result = Test-NetConnection -ComputerName $HostName -Port $Port -WarningAction SilentlyContinue
    if ($result.TcpTestSucceeded) {
        Write-Host "  [OK]   $Name ($HostName`:$Port) reachable" -ForegroundColor Green
        return $true
    } else {
        Write-Host "  [FAIL] $Name ($HostName`:$Port) unreachable" -ForegroundColor Red
        return $false
    }
}

function Test-Api {
    param([string]$Url, [string]$Name)
    try {
        $resp = Invoke-RestMethod -Uri $Url -TimeoutSec 5 -UseBasicParsing
        Write-Host "  [OK]   $Name returned 200" -ForegroundColor Green
        return $resp
    } catch {
        Write-Host "  [FAIL] $Name request failed: $($_.Exception.Message)" -ForegroundColor Red
        return $null
    }
}

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Seckill Intelligence Platform - Health Check" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# ---- 1. Infrastructure ports ----
Write-Host "[1/5] Checking infrastructure ports..." -ForegroundColor Yellow
$mysqlOk = Test-Port "localhost" 3306 "MySQL"
$redisOk = Test-Port "localhost" 6379 "Redis"
$mqOk    = Test-Port "localhost" 5672 "RabbitMQ"
Write-Host ""

# ---- 2. Java backend ----
Write-Host "[2/5] Checking Java Seckill backend (8080)..." -ForegroundColor Yellow
$javaOk = Test-Port "localhost" 8080 "Java Seckill"
if ($javaOk) {
    Write-Host ""
    Write-Host "  Calling Metrics API..." -ForegroundColor Gray
    $dash = Test-Api "http://localhost:8080/seckill/metrics/dashboard" "Metrics Dashboard"
    if ($dash) {
        Write-Host ""
        Write-Host "  --- Latest Snapshot ---" -ForegroundColor Cyan
        $snap = $dash.snapshot
        if ($snap -and $snap.Count -gt 0) {
            Write-Host "    QPS:          $($snap.qps) req/s"
            Write-Host "    Avg RT:       $($snap.avgRtMs) ms"
            Write-Host "    Success Rate: $($snap.successRate)%"
            Write-Host "    Stock Left:   $($snap.stock) / $($snap.initialStock)"
            Write-Host "    Stock Pct:    $($snap.stockPercent)%"
            Write-Host "    Total Req:    $($snap.totalRequests)"
            Write-Host "    History Cnt:  $($dash.history.Count)"
        } else {
            Write-Host "    (Metrics warming up, re-run after 10s)" -ForegroundColor Yellow
        }
        Write-Host ""
        Write-Host "  --- Alerts ---" -ForegroundColor Cyan
        Write-Host "    Stock Alert:   $($dash.alerts.stockWarning)"
        Write-Host "    Exception Alert: $($dash.alerts.exceptionWarning)"
    }
}
Write-Host ""

# ---- 3. Goods list API ----
Write-Host "[3/5] Checking Goods List API..." -ForegroundColor Yellow
$goods = Test-Api "http://localhost:8080/seckill/goods/list" "Goods List"
if ($goods) {
    Write-Host "    Goods count: $($goods.Count)"
}
Write-Host ""

# ---- 4. AI Scheduler ----
Write-Host "[4/5] Checking Python AI Scheduler (8000)..." -ForegroundColor Yellow
$aiOk = Test-Port "localhost" 8000 "AI Scheduler"
if ($aiOk) {
    Write-Host ""
    Write-Host "  Calling AI Decision API..." -ForegroundColor Gray
    $decision = Test-Api "http://localhost:8000/ai/decision" "AI Decision"
    if ($decision) {
        Write-Host ""
        Write-Host "  --- Latest Decision ---" -ForegroundColor Cyan
        Write-Host "    Intent:       $($decision.intent)"
        Write-Host "    Action:       $($decision.action)"
        Write-Host "    Target Rate:  $($decision.target_rate_qps) QPS"
        Write-Host "    Reasoning:    $($decision.reasoning)"
    }
}
Write-Host ""

# ---- 5. Dashboard ----
Write-Host "[5/5] Checking Dashboard static server (8088)..." -ForegroundColor Yellow
$dashOk = Test-Port "localhost" 8088 "Dashboard"
if ($dashOk) {
    Write-Host "  Dashboard URL: http://localhost:8088" -ForegroundColor Green
}
Write-Host ""

# ---- Summary ----
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "  Summary" -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

$allOk = $true
$checks = @(
    @{Name="MySQL";       Ok=$mysqlOk},
    @{Name="Redis";       Ok=$redisOk},
    @{Name="RabbitMQ";    Ok=$mqOk},
    @{Name="Java Backend"; Ok=$javaOk},
    @{Name="AI Scheduler"; Ok=$aiOk},
    @{Name="Dashboard";   Ok=$dashOk}
)

foreach ($c in $checks) {
    $status = if ($c.Ok) { "[PASS]" } else { "[FAIL]" }
    $color  = if ($c.Ok) { "Green" } else { "Red" }
    Write-Host "  $status  $($c.Name)" -ForegroundColor $color
    if (-not $c.Ok) { $allOk = $false }
}

Write-Host ""
if ($allOk) {
    Write-Host "  >>> All services are running! <<<" -ForegroundColor Green
} else {
    Write-Host "  >>> Some services are down, check logs above <<<" -ForegroundColor Yellow
}
Write-Host ""
