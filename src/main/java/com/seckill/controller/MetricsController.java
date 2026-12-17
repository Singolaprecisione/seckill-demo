package com.seckill.controller;

import com.seckill.config.SeckillMetrics;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * 监控指标 REST 接口。
 * - /seckill/metrics/snapshot   最新一次10秒窗口快照（QPS/RT/库存/成功率等）
 * - /seckill/metrics/history    最近120条历史快照（大屏滚动曲线用）
 * - /seckill/metrics/dashboard  聚合视图：最新快照 + 历史 + 告警状态
 *
 * 这些接口供：
 *   1) Vue3 可视化运营大屏轮询调用
 *   2) Python FastAPI 智能调度服务读取并做自适应限流/风控决策
 */
@RestController
@RequestMapping("/seckill/metrics")
public class MetricsController {

    @Autowired
    private SeckillMetrics metrics;

    @GetMapping("/snapshot")
    public ResponseEntity<Map<String, Object>> snapshot() {
        Map<String, Object> snap = metrics.getLatestSnapshot();
        if (snap == null || snap.isEmpty()) {
            Map<String, Object> empty = new LinkedHashMap<>();
            empty.put("status", "warming_up");
            empty.put("message", "监控系统尚在预热，10秒后可获取首次快照");
            return ResponseEntity.ok(empty);
        }
        return ResponseEntity.ok(snap);
    }

    @GetMapping("/history")
    public ResponseEntity<Map<String, Object>> history() {
        List<Map<String, Object>> history = metrics.getHistory();
        Map<String, Object> resp = new LinkedHashMap<>();
        resp.put("count", history.size());
        resp.put("history", history);
        return ResponseEntity.ok(resp);
    }

    @GetMapping("/dashboard")
    public ResponseEntity<Map<String, Object>> dashboard() {
        Map<String, Object> snap = metrics.getLatestSnapshot();
        List<Map<String, Object>> history = metrics.getHistory();

        Map<String, Object> resp = new LinkedHashMap<>();
        resp.put("snapshot", snap == null ? new LinkedHashMap<>() : snap);
        resp.put("history", history);
        resp.put("alerts", buildAlerts(snap));
        return ResponseEntity.ok(resp);
    }

    private Map<String, Object> buildAlerts(Map<String, Object> snap) {
        Map<String, Object> alerts = new LinkedHashMap<>();
        if (snap == null || snap.isEmpty()) {
            alerts.put("stockWarning", false);
            alerts.put("exceptionWarning", false);
            return alerts;
        }
        double stockPercent = toDouble(snap.get("stockPercent"));
        double exceptionRate = toDouble(snap.get("exceptionRate"));
        alerts.put("stockWarning", stockPercent >= 0 && stockPercent < 10);
        alerts.put("stockPercent", stockPercent);
        alerts.put("exceptionWarning", exceptionRate > 1);
        alerts.put("exceptionRate", exceptionRate);
        return alerts;
    }

    private double toDouble(Object o) {
        if (o == null) return -1;
        if (o instanceof Number) return ((Number) o).doubleValue();
        try { return Double.parseDouble(o.toString()); } catch (Exception e) { return -1; }
    }
}
