@echo off
chcp 65001 >nul

REM ============================================================
REM  智能秒杀运营中台 · 停止脚本 (Windows)
REM  用法: 双击运行 stop-all.cmd
REM  功能: 关闭 Java / Python AI / 大屏 的命令行窗口
REM ============================================================

echo.
echo  ============================================================
echo    智能秒杀运营中台 · 停止所有服务
echo  ============================================================
echo.

REM ---- 关闭按窗口标题匹配的进程 ----
echo  [1/3] 停止 Java 秒杀后端 (seckill-java-8080)...
taskkill /FI "WINDOWTITLE eq seckill-java-8080*" /T /F 2>nul
if errorlevel 1 (
    echo        未找到运行中的 Java 后端窗口
) else (
    echo        已停止
)

echo  [2/3] 停止 Python AI 调度服务 (ai-scheduler-8000)...
taskkill /FI "WINDOWTITLE eq ai-scheduler-8000*" /T /F 2>nul
if errorlevel 1 (
    echo        未找到运行中的 AI 调度窗口
) else (
    echo        已停止
)

echo  [3/3] 停止大屏静态服务 (dashboard-8088)...
taskkill /FI "WINDOWTITLE eq dashboard-8088*" /T /F 2>nul
if errorlevel 1 (
    echo        未找到运行中的大屏窗口
) else (
    echo        已停止
)

echo.
echo  ============================================================
echo    所有应用层服务已停止
echo  ============================================================
echo.
echo    注意: MySQL / Redis / RabbitMQ 为独立安装的服务，
echo    如需停止请自行在系统服务中操作。
echo.
pause
