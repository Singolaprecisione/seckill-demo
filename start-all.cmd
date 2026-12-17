@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion

REM ============================================================
REM  智能秒杀运营中台 · 一键启动脚本 (Windows)
REM  用法: 双击运行 start-all.cmd
REM  功能: 环境检查 -> 启动Java后端 -> 启动AI调度 -> 打开大屏
REM ============================================================

echo.
echo  ============================================================
echo    智能秒杀运营中台 · 一键启动
echo  ============================================================
echo.

REM ---- 项目根目录 ----
set "PROJECT_ROOT=%~dp0"
set "PROJECT_ROOT=%PROJECT_ROOT:~0,-1%"

REM ---- Maven 路径（自动探测）----
set "MVN_CMD=mvn"
where mvn >nul 2>&1
if errorlevel 1 (
    if exist "D:\apache-maven-3.6.3\bin\mvn.cmd" (
        set "MVN_CMD=D:\apache-maven-3.6.3\bin\mvn.cmd"
        echo  [INFO] 使用 Maven: !MVN_CMD!
    ) else (
        echo  [ERROR] 未找到 Maven，请安装 Maven 或修改脚本中的路径
        pause
        exit /b 1
    )
)

REM ---- Python 路径 ----
set "PY_CMD=python"
where python >nul 2>&1
if errorlevel 1 (
    echo  [ERROR] 未找到 Python，请安装 Python 3.10+
    pause
    exit /b 1
)

REM ---- 环境检查 ----
echo  [1/4] 检查运行环境...
echo.

REM 检查 Java
java -version >nul 2>&1
if errorlevel 1 (
    echo  [ERROR] 未找到 Java，请安装 JDK 8
    pause
    exit /b 1
)
for /f "tokens=3" %%g in ('java -version 2^>^&1 ^| findstr /i "version"') do (
    echo  [OK] Java: %%g
    goto :java_done
)
:java_done

REM 检查 MySQL 端口
echo  [..] 检查 MySQL (3306)...
powershell -Command "Test-NetConnection -ComputerName localhost -Port 3306 -WarningAction SilentlyContinue" | findstr /i "TcpTestSucceeded" | findstr "True" >nul
if errorlevel 1 (
    echo  [WARN] MySQL 3306 不可达，请先启动 MySQL
    echo         确认数据库 seckill 已创建，且 application-dev.yml 配置正确
    choice /C Y /M "  仍要继续启动 Java 后端吗"
    if errorlevel 2 goto :abort
) else (
    echo  [OK] MySQL 3306 可达
)

REM 检查 Redis 端口
echo  [..] 检查 Redis (6379)...
powershell -Command "Test-NetConnection -ComputerName localhost -Port 6379 -WarningAction SilentlyContinue" | findstr /i "TcpTestSucceeded" | findstr "True" >nul
if errorlevel 1 (
    echo  [WARN] Redis 6379 不可达，请先启动 Redis
    choice /C Y /M "  仍要继续启动 Java 后端吗"
    if errorlevel 2 goto :abort
) else (
    echo  [OK] Redis 6379 可达
)

REM 检查 RabbitMQ 端口
echo  [..] 检查 RabbitMQ (5672)...
powershell -Command "Test-NetConnection -ComputerName localhost -Port 5672 -WarningAction SilentlyContinue" | findstr /i "TcpTestSucceeded" | findstr "True" >nul
if errorlevel 1 (
    echo  [WARN] RabbitMQ 5672 不可达，请先启动 RabbitMQ
    choice /C Y /M "  仍要继续启动 Java 后端吗"
    if errorlevel 2 goto :abort
) else (
    echo  [OK] RabbitMQ 5672 可达
)

echo.
echo  [2/4] 安装 Python AI 调度依赖...
cd /d "%PROJECT_ROOT%\ai-scheduler"
%PY_CMD% -m pip install -r requirements.txt -q 2>nul
if errorlevel 1 (
    echo  [WARN] Python 依赖安装失败，尝试继续...
) else (
    echo  [OK] Python 依赖已就绪
)

echo.
echo  [3/4] 启动 Java 秒杀后端 (端口 8080)...
echo        （新窗口打开，关闭窗口即停止后端）
cd /d "%PROJECT_ROOT%"
start "seckill-java-8080" cmd /k "cd /d "%PROJECT_ROOT%" && "%MVN_CMD%" spring-boot:run"

echo        等待 Java 后端启动 (约 20 秒)...
timeout /t 20 /nobreak >nul

REM 验证 Java 端口
powershell -Command "Test-NetConnection -ComputerName localhost -Port 8080 -WarningAction SilentlyContinue" | findstr /i "TcpTestSucceeded" | findstr "True" >nul
if errorlevel 1 (
    echo  [WARN] Java 后端 8080 尚未就绪，可能仍在启动中
    echo         你可以稍后手动运行验证脚本 verify.ps1
) else (
    echo  [OK] Java 后端 8080 已就绪
)

echo.
echo  [3.5] 启动 Python AI 调度服务 (端口 8000)...
echo        （新窗口打开，关闭窗口即停止调度服务）
cd /d "%PROJECT_ROOT%\ai-scheduler"
start "ai-scheduler-8000" cmd /k "cd /d "%PROJECT_ROOT%\ai-scheduler" && %PY_CMD% main.py"

echo        等待 AI 调度服务启动 (约 5 秒)...
timeout /t 5 /nobreak >nul

powershell -Command "Test-NetConnection -ComputerName localhost -Port 8000 -WarningAction SilentlyContinue" | findstr /i "TcpTestSucceeded" | findstr "True" >nul
if errorlevel 1 (
    echo  [WARN] AI 调度服务 8000 尚未就绪
) else (
    echo  [OK] AI 调度服务 8000 已就绪
)

echo.
echo  [4/4] 打开可视化大屏...
echo        大屏地址: http://localhost:8088
echo        （直接打开 dashboard/index.html 也可以）
cd /d "%PROJECT_ROOT%\dashboard"
start "dashboard-8088" cmd /k "cd /d "%PROJECT_ROOT%\dashboard" && %PY_CMD% -m http.server 8088"
timeout /t 2 /nobreak >nul
start http://localhost:8088

echo.
echo  ============================================================
echo    全部启动完成！
echo  ============================================================
echo.
echo    访问地址:
echo      大屏:           http://localhost:8088
echo      Java Metrics:   http://localhost:8080/seckill/metrics/dashboard
echo      AI 调度决策:    http://localhost:8000/ai/decision
echo      RabbitMQ 管理:  http://localhost:15672 (guest/guest)
echo.
echo    停止服务:
echo      运行 stop-all.cmd  或 直接关闭各命令行窗口
echo.
pause
exit /b 0

:abort
echo.
echo  [ABORT] 用户取消启动
pause
exit /b 1
