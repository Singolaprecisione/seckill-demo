package com.seckill.config;

import org.redisson.api.RAtomicLong;
import org.redisson.api.RedissonClient;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;

import javax.annotation.PostConstruct;
import java.util.concurrent.ConcurrentLinkedDeque;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.LongAdder;

/**
 * 秒杀监控指标采集器。
 * 除了打印日志外，现在维护一份可被 REST 接口查询的实时快照与历史环形缓冲区，
 * 供 Vue3 可视化大屏与 Python AI 调度层读取。
 */
@Component
@EnableScheduling
public class SeckillMetrics {

    private static final Logger log = LoggerFactory.getLogger("SECKILL-MONITOR");

    /** 历史快照最多保留条数（大屏滚动图表用）。 */
    private static final int MAX_HISTORY = 120;

    @Autowired
    private RedissonClient redissonClient;

    // 请求计数器
    private final LongAdder totalRequests = new LongAdder();
    private final LongAdder successRequests = new LongAdder();
    private final LongAdder failStockOut = new LongAdder();
    private final LongAdder failDuplicate = new LongAdder();
    private final LongAdder failBusy = new LongAdder();
    private final LongAdder failOther = new LongAdder();
    private final LongAdder totalResponseTime = new LongAdder();

    // 上一周期快照（用于QPS计算）
    private final AtomicLong lastTotalRequests = new AtomicLong(0);
    private final AtomicLong lastTotalResponseTime = new AtomicLong(0);

    // 异常计数器
    private final LongAdder exceptionCount = new LongAdder();

    // 初始库存（从Redis读取）
    private volatile long initialStock = -1;

    /** 最近一次计算出的快照（供 /seckill/metrics 接口读取）。 */
    private volatile java.util.Map<String, Object> latestSnapshot = new java.util.LinkedHashMap<>();

    /** 历史快照环形缓冲。 */
    private final ConcurrentLinkedDeque<java.util.Map<String, Object>> history = new ConcurrentLinkedDeque<>();

    @PostConstruct
    public void init() {
        log.info("========== 秒杀监控系统启动 ==========");
    }

    @Scheduled(initialDelay = 5000, fixedRate = 60000)
    public void initStock() {
        if (initialStock <= 0) {
            RAtomicLong stock = redissonClient.getAtomicLong("seckill:stock:1");
            long s = stock.get();
            if (s > 0) {
                initialStock = s;
                log.info("[INIT] 初始库存记录: {}", initialStock);
            }
        }
    }

    public void recordSuccess(long responseTimeMs) {
        totalRequests.increment();
        successRequests.increment();
        totalResponseTime.add(responseTimeMs);
    }

    public void recordFailStockOut() {
        totalRequests.increment();
        failStockOut.increment();
    }

    public void recordFailDuplicate() {
        totalRequests.increment();
        failDuplicate.increment();
    }

    public void recordFailBusy() {
        totalRequests.increment();
        failBusy.increment();
    }

    public void recordFailOther() {
        totalRequests.increment();
        failOther.increment();
    }

    public void recordException() {
        exceptionCount.increment();
    }

    @Scheduled(fixedRate = 10000)
    public void reportMetrics() {
        long total = totalRequests.sum();
        long success = successRequests.sum();
        long lastTotal = lastTotalRequests.getAndSet(total);
        long lastRtSum = lastTotalResponseTime.getAndSet(totalResponseTime.sum());
        long stockOut = failStockOut.sum();
        long dup = failDuplicate.sum();
        long busy = failBusy.sum();
        long other = failOther.sum();
        long fail = stockOut + dup + busy + other;
        long exceptions = exceptionCount.sum();

        // 库存查询
        long stock = -1;
        try {
            RAtomicLong stockAtomic = redissonClient.getAtomicLong("seckill:stock:1");
            stock = stockAtomic.get();
        } catch (Exception e) {
            log.warn("[STOCK] 库存查询失败: {}", e.getMessage());
        }

        // QPS (最近10秒)
        long intervalRequests = total - lastTotal;
        double qps = intervalRequests / 10.0;
        long intervalRtSum = totalResponseTime.sum() - lastRtSum;
        double avgRt = intervalRequests > 0 ? intervalRtSum * 1.0 / intervalRequests : 0;
        double successRate = total > 0 ? success * 100.0 / total : 0;
        double failRate = total > 0 ? fail * 100.0 / total : 0;
        double stockPercent = (stock >= 0 && initialStock > 0) ? stock * 100.0 / initialStock : -1;
        double exceptionRate = total > 0 ? exceptions * 100.0 / total : 0;

        log.info("========== 秒杀监控 (10秒快照) ==========");
        log.info("[QPS]      请求: {} | QPS: {} req/s", intervalRequests, String.format("%.1f", qps));
        log.info("[RT]       平均响应: {} ms", String.format("%.1f", avgRt));
        log.info("[RATE]     成功率: {}% | 失败率: {}%", String.format("%.1f", successRate), String.format("%.1f", failRate));
        log.info("[STOCK]    剩余库存: {}", stock);
        log.info("[BREAKDOWN] 成功:{} | 库存不足:{} | 重复:{} | 繁忙:{} | 其他:{} | 异常:{}",
                success, stockOut, dup, busy, other, exceptions);
        log.info("==========================================");

        // === 构建快照（供 REST 接口 + 大屏 + AI 调度层使用）===
        java.util.Map<String, Object> snap = new java.util.LinkedHashMap<>();
        snap.put("timestamp", System.currentTimeMillis());
        snap.put("intervalRequests", intervalRequests);
        snap.put("qps", round1(qps));
        snap.put("avgRtMs", round1(avgRt));
        snap.put("successRate", round1(successRate));
        snap.put("failRate", round1(failRate));
        snap.put("exceptionRate", round2(exceptionRate));
        snap.put("stock", stock);
        snap.put("initialStock", initialStock);
        snap.put("stockPercent", round1(stockPercent));
        snap.put("totalRequests", total);
        snap.put("successRequests", success);
        snap.put("failStockOut", stockOut);
        snap.put("failDuplicate", dup);
        snap.put("failBusy", busy);
        snap.put("failOther", other);
        snap.put("exceptionCount", exceptions);
        latestSnapshot = snap;

        // 写入历史环形缓冲
        history.addLast(snap);
        while (history.size() > MAX_HISTORY) {
            history.pollFirst();
        }

        // === 告警规则 ===
        if (stockPercent >= 0 && stockPercent < 10) {
            log.warn("!!!! [库存告警] 库存低于10% ! 剩余:{} / 初始:{} ({}%)", stock, initialStock, String.format("%.1f", stockPercent));
        }
        if (stock == 0) {
            log.warn("!!!! [库存告警] 库存已耗尽！秒杀即将结束");
        }
        if (intervalRequests > 10 && exceptionRate > 1) {
            log.warn("!!!! [异常告警] 异常率: {}% > 1% 阈值", String.format("%.2f", exceptionRate));
        }
    }

    @Scheduled(fixedRate = 60000)
    public void reportStockWarning() {
        long stock = -1;
        try {
            stock = redissonClient.getAtomicLong("seckill:stock:1").get();
        } catch (Exception e) {
            return;
        }
        if (stock >= 0 && initialStock > 0) {
            double pct = stock * 100.0 / initialStock;
            log.info("[库存快照] 剩余:{} / 初始:{} ({}%)", stock, initialStock, String.format("%.1f", pct));
        }
    }

    /** 供 REST 接口读取的最新快照。 */
    public java.util.Map<String, Object> getLatestSnapshot() {
        return latestSnapshot;
    }

    /** 供大屏滚动图表读取的历史快照列表（按时间正序）。 */
    public java.util.List<java.util.Map<String, Object>> getHistory() {
        return new java.util.ArrayList<>(history);
    }

    private static double round1(double v) {
        return Math.round(v * 10.0) / 10.0;
    }

    private static double round2(double v) {
        return Math.round(v * 100.0) / 100.0;
    }
}
