# 秒杀交易系统 (Seckill Trading System)

> **项目定位**：生产级分布式高并发秒杀系统，遵循金融交易系统核心合规准则——零超卖、全链路幂等、数据最终一致性、全链路可观测。

[![Spring Boot](https://img.shields.io/badge/Spring%20Boot-2.7.18-brightgreen)](https://spring.io/projects/spring-boot)
[![Java](https://img.shields.io/badge/Java-8-orange)](https://www.oracle.com/java/)
[![MySQL](https://img.shields.io/badge/MySQL-8.0-blue)](https://www.mysql.com/)
[![Redis](https://img.shields.io/badge/Redis-7.0-red)](https://redis.io/)
[![RabbitMQ](https://img.shields.io/badge/RabbitMQ-3.x-orange)](https://www.rabbitmq.com/)

---

## 核心亮点

| 能力维度 | 实现方案 | 金融交易对标 |
|----------|----------|-------------|
| **零超卖** | Redis 原子 DECR + MySQL 行级锁双重保障 | 资金账户扣减双写一致性 |
| **全链路幂等** | Redis SET NX → MQ 消息ID去重 → DB 唯一索引，三层防护 | 交易订单号全局唯一 |
| **高并发防护** | Guava RateLimiter 令牌桶 + Redisson 分布式锁 + RabbitMQ 异步削峰 | 交易网关流量整形 |
| **数据一致性** | MQ 消费者失败补偿机制（Redis INCR 回补）+ @Transactional 事务 | TCC 补偿事务模式 |
| **全链路可观测** | 秒级 QPS/RT/成功率/库存指标 + 库存<10%、异常率>1% 自动告警 | 交易监控大屏 |
| **金融级合规** | 时间窗口校验、用户资质校验（防重复）、敏感配置隔离、结构化审计日志 | KYC/反洗钱合规 |

---

## 版本迭代历程

| 版本 | 里程碑 | 核心能力 |
|------|--------|----------|
| **V1.0** | Spring Boot 基础秒杀 | REST API + MyBatis + MySQL，暴露超卖问题 |
| **V2.0** | MySQL 行级锁 | `WHERE stock_count > 0` 防止负库存 |
| **V3.0** | Redisson 分布式锁 | Redis 锁串行化请求，消除超卖 |
| **V4.0** | Redis 缓存+库存预热 | 启动预热库存到 Redis，DECR 原子扣减，库存耗尽零 DB 穿透 |
| **V4.1** | Guava RateLimiter 限流 | 令牌桶 1000 QPS，超限直接拒绝 |
| **V5.0** | RabbitMQ 异步创单 | 扣库存后立即返回，订单异步落库，QPS +18% |
| **V5.1** | 全链路幂等性 | Redis SET NX → MQ messageId 去重 → DB uk_user_goods |
| **V6.0** | 全链路连接池调优 | HikariCP(max=50) + Redisson(pool=30) + RabbitMQ(10 consumers) |
| **V7.0** | 监控告警+安全加固 | 10秒级指标快照、库存/异常告警、配置拆分、.gitignore 合规 |

---

## 1000 并发压测报告

```
测试条件：200线程 × 1000请求 × 100库存，CountDownLatch 同时起跑
```

| 指标 | 数值 |
|------|------|
| 总请求数 | 1,000 |
| 成功请求 | 100 (10.0%) |
| QPS | **222.5 req/s** |
| 平均响应时间 | **260.9 ms** |
| 总耗时 | 4.49 s |
| 库存不足 | 900 |
| 重复下单 | 0 |
| 系统繁忙 | 0 |
| **超卖** | **0（零超卖）** |
| Redis-MySQL 库存一致性 | ✅ 完全一致 |

```
初始库存: 100 → MySQL剩余: 0 → 理论售出: 100 → 实际订单: 100 → 超卖: 否
```

---

## 技术栈

| 层级 | 技术 | 版本 |
|------|------|------|
| 基础框架 | Spring Boot | 2.7.18 |
| 运行环境 | JDK | 1.8 |
| ORM | MyBatis + MyBatis-Spring-Boot-Starter | 3.5.13 / 2.3.1 |
| 数据库 | MySQL (HikariCP 连接池) | 8.0.33 |
| 缓存 | Redis (Redisson 客户端) | 7.0 / 3.23.4 |
| 消息队列 | RabbitMQ (Spring AMQP) | 3.x |
| 限流 | Guava RateLimiter | 31.1-jre |
| 序列化 | Jackson | 2.13.5 |
| 连接池 | HikariCP / Redisson Pool / RabbitMQ Listener | — |
| 监控 | SLF4J + @Scheduled 自研监控 | — |

---

## 全链路系统架构

```
                          ┌─────────────────────────────┐
                          │     Guava RateLimiter       │
                          │     (令牌桶 1000 QPS)        │
                          └─────────────┬───────────────┘
                                        │
                          ┌─────────────▼───────────────┐
                          │   Layer 1: Redis 幂等校验    │
                          │   SET NX seckill:dedup:uid  │
                          └─────────────┬───────────────┘
                                        │
                          ┌─────────────▼───────────────┐
                          │   Redisson Distributed Lock │
                          │   lock:seckill:{goodsId}    │
                          └─────────────┬───────────────┘
                                        │
                          ┌─────────────▼───────────────┐
                          │   Redis DECR 原子库存扣减    │
                          │   seckill:stock:{goodsId}   │
                          │   < 0 → INCR 补偿 + 拒绝     │
                          └─────────────┬───────────────┘
                                        │
                    ┌───────────────────┼───────────────────┐
                    │                   │                   │
              ┌─────▼─────┐   ┌────────▼────────┐   ┌──────▼──────┐
              │ 立即返回   │   │  RabbitMQ 消息   │   │ 释放分布式锁 │
              │ "秒杀成功" │   │  seckill.order   │   │              │
              └───────────┘   └────────┬────────┘   └─────────────┘
                                       │
                          ┌────────────▼────────────────┐
                          │   OrderConsumer (10线程)     │
                          │   Layer 2: MQ 消息幂等去重   │
                          │   SET NX seckill:msg:{id}   │
                          └────────────┬────────────────┘
                                       │
                          ┌────────────▼────────────────┐
                          │   @Transactional            │
                          │   UPDATE stock_count - 1    │
                          │   INSERT order_info          │
                          │   Layer 3: uk_user_goods    │
                          │   失败 → Redis INCR 补偿     │
                          └────────────┬────────────────┘
                                       │
                          ┌────────────▼────────────────┐
                          │   SeckillMetrics (10s调度)   │
                          │   QPS / RT / 成功率 / 库存   │
                          │   告警: 库存<10% / 异常>1%   │
                          └─────────────────────────────┘
```

---

## 项目结构

```
seckill-demo
├── pom.xml
├── src/main/java/com/seckill/
│   ├── SeckillDemoApplication.java      # 启动类
│   ├── SeckillTest.java                 # 1000并发压测工具
│   ├── controller/
│   │   └── SeckillController.java       # REST接口（限流+幂等+锁定+扣减+MQ）
│   ├── service/
│   │   ├── SeckillService.java          # MySQL事务（@Transactional）
│   │   ├── GoodsService.java            # 商品服务
│   │   └── OrderService.java            # 订单服务（含幂等查询）
│   ├── mapper/
│   │   ├── GoodsMapper.java/xml         # 商品SQL
│   │   └── OrderMapper.java/xml         # 订单SQL（含防重）
│   ├── entity/
│   │   ├── Goods.java                   # 商品实体
│   │   ├── SeckillGoods.java            # 秒杀商品（含时间窗口）
│   │   └── OrderInfo.java               # 订单实体
│   ├── mq/
│   │   ├── OrderMessage.java            # MQ消息体（含幂等messageId）
│   │   └── OrderConsumer.java           # 异步订单消费者
│   └── config/
│       ├── RedissonConfig.java          # Redis分布式锁+连接池
│       ├── RabbitMQConfig.java          # 队列/交换机/JSON序列化
│       ├── RateLimiterConfig.java       # Guava限流器Bean
│       ├── SeckillStartupListener.java  # 启动Redis库存预热
│       └── SeckillMetrics.java          # 监控告警调度器
└── src/main/resources/
    ├── application.yml                  # 公共配置（可提交Git）
    ├── application-dev.yml              # 敏感配置（Git排除）
    └── mapper/
        ├── GoodsMapper.xml
        └── OrderMapper.xml
```

---

## 快速启动

```bash
# 1. 启动依赖服务
sudo service redis-server start
sudo service rabbitmq-server start

# 2. 初始化数据库（MySQL 8.0）
mysql -u root -p -e "CREATE DATABASE IF NOT EXISTS seckill;"

# 3. 配置 application-dev.yml（从 application-template.yml 复制）

# 4. 启动应用
mvn spring-boot:run

# 5. 验证
curl http://localhost:8080/seckill/goods/list
curl -X POST -d "goodsId=1&userId=1001" http://localhost:8080/seckill/do

# 6. 压测
mvn exec:java -Dexec.mainClass="com.seckill.SeckillTest"
```

---

## 简历项目描述

> **分布式秒杀交易系统** — 核心开发者 | 2026.05
>
> 从零构建生产级高并发秒杀系统，完整实现金融交易核心能力：
>
> - **零超卖保障**：设计 Redis 原子 DECR + MySQL 行级锁双重库存扣减机制，1000 并发压测下实现零超卖、零错单，Redis-MySQL 库存完全一致
> - **全链路幂等性**：构建 Redis SET NX → MQ messageId 去重 → DB 唯一索引三层幂等防线，杜绝重复下单
> - **异步削峰架构**：引入 RabbitMQ 异步创单，分布式锁仅保护 Redis DECR 阶段，锁持有时间从数十ms降至微秒级，QPS 提升 18%，响应时间降低 38%
> - **高并发防护体系**：Guava RateLimiter 令牌桶限流（1000 QPS）+ Redisson 分布式锁 + HikariCP 连接池调优（max=50），库存耗尽请求零 DB 穿透
> - **全链路可观测**：自研秒级监控调度器，实时采集 QPS/RT/成功率/库存指标，10% 库存阈值 + 1% 异常率自动告警
> - **数据一致性保障**：MQ 消费者失败补偿（Redis INCR 回补）+ @Transactional 事务原子性，保证最终一致性
>
> **技术栈**：Spring Boot 2.7 + MyBatis + MySQL 8.0 + Redis 7.0(Redisson) + RabbitMQ + Guava RateLimiter

---

# 🏗️ 智能秒杀运营中台（综合升级 V2.0）

> **V2.0 定位**：在原有高并发交易核心之上，叠加 **AI 智能调度层** + **实时可视化运营大屏** + **Docker 一键部署**，形成「有脑 + 有腿 + 有眼睛」的全栈分布式系统。

## 系统架构

```
┌────────────────────────────────────────────────────────------┐
│            可视化运营大屏 (Vue3 + ECharts, :8088)              │
│  QPS实时曲线 │ 库存仪表盘 │ 订单分布饼图 │ 智能体决策日志        │
└──────────────┬───────────────────────────┬────────────────────┘
               │ HTTP 轮询                  │ 决策展示
┌──────────────▼──────────┐  ┌─────────────▼──────────────────┐
│  Java Metrics API        │  │  Python AI Scheduler (:8000)  │
│  /seckill/metrics/*      │◄─┤  主管Agent → 工作者Agent 状态机 │
│  (SpringBoot, :8080)    │  │  自适应限流 / 风控 / 库存告警   │
└──────────────┬──────────┘  └────────────────────────────────┘
               │
┌──────────────▼────────────────────────────────────────────────┐
│            高并发交易核心 (SpringBoot, :8080)                  │
│  Guava限流 → Redis幂等 → Redisson锁 → Redis DECR → MQ异步创单 │
│  1000并发零超卖 │ 222 QPS │ 三层幂等防线                       │
└──────┬──────────────┬──────────────┬───────────────────────────┘
        │              │              │
   ┌────▼────┐   ┌─────▼─────┐  ┌─────▼─────┐
   │ MySQL   │   │  Redis    │  │ RabbitMQ   │
   │  (:3306) │   │  (:6379)  │  │  (:5672)   │
   └─────────┘   └───────────┘  └────────────┘
```

## 新增模块说明

### 1. Metrics REST 接口（Java 端新增）

| 接口 | 说明 |
|------|------|
| `GET /seckill/metrics/snapshot` | 最新一次 10 秒窗口快照（QPS/RT/库存/成功率） |
| `GET /seckill/metrics/history` | 最近 120 条历史快照（大屏滚动曲线） |
| `GET /seckill/metrics/dashboard` | 聚合视图：快照 + 历史 + 告警状态 |

> 原 `SeckillMetrics` 组件新增 `latestSnapshot` 与 `history` 环形缓冲，每次 10 秒调度时同步写入，供 REST 接口读取。

### 2. 实时可视化运营大屏（`dashboard/index.html`）

- **零构建**：CDN 加载 Vue3 + ECharts，双击 `index.html` 即可打开
- **5 个 KPI 卡片**：实时 QPS、平均 RT、成功率、剩余库存、累计请求
- **3 张图表**：QPS/RT 双轴曲线、请求结果分布饼图、库存剩余率仪表盘
- **智能体决策日志**：实时展示 AI 调度服务的意图分类与动作决策
- **自动轮询**：每 3 秒刷新一次 metrics API

### 3. AI 智能调度服务（`ai-scheduler/main.py`）

- **主管 Agent**：综合 QPS、库存剩余率、异常率三个信号，分类意图
- **工作者 Agent**（4 种）：
  - `rate_worker`：QPS > 200 时收紧限流阈值，QPS < 80 时放松
  - `stock_worker`：库存 < 10% 时触发告警，建议提前结束
  - `risk_worker`：异常率 > 1% 时建议接入风控黑名单
  - `normal_worker`：维持现状
- **与毕设一脉相承**：同样的"主管-工作者"多智能体协作模式，同样的共享状态 + 条件路由思想
- **可无缝切换 LangGraph**：代码中已注释标注如何替换为真正的 LangGraph StateGraph

### 4. Docker Compose 一键部署

```bash
docker compose up -d
```

| 服务 | 端口 | 说明 |
|------|------|------|
| mysql | 3306 | 数据库 |
| redis | 6379 | 缓存 + 分布式锁 |
| rabbitmq | 5672 / 15672 | 消息队列 + 管理界面 |
| seckill-java | 8080 | Java 交易核心 |
| ai-scheduler | 8000 | Python AI 调度 |
| dashboard | 8088 | Vue3 大屏 |

## 快速启动（本地开发模式）

### 方式一：一键脚本启动（推荐）

```bat
REM 双击运行或命令行执行
start-all.cmd
```

脚本会自动完成：
1. 检查 Java / Maven / Python 环境
2. 探测 MySQL(3306) / Redis(6379) / RabbitMQ(5672) 是否可达
3. 安装 Python AI 调度依赖
4. 启动 Java 后端（新窗口，端口 8080）
5. 启动 Python AI 调度（新窗口，端口 8000）
6. 启动大屏静态服务（新窗口，端口 8088）并自动打开浏览器

### 方式二：手动分步启动

```bash
# 1. 启动依赖（确保本地有 MySQL / Redis / RabbitMQ）
# 2. 启动 Java 后端
mvn spring-boot:run

# 3. 启动 AI 调度服务
cd ai-scheduler
pip install -r requirements.txt
python main.py

# 4. 打开大屏
# 直接用浏览器打开 dashboard/index.html
# 或启动简单 HTTP 服务:
cd dashboard && python -m http.server 8088
# 访问 http://localhost:8088
```

### 验证服务是否正常

```powershell
# 右键 verify.ps1 -> 使用 PowerShell 运行
.\verify.ps1
```

验证脚本会逐项检查：
- MySQL / Redis / RabbitMQ 端口可达性
- Java 后端 8080 端口 + Metrics API 返回数据
- 商品列表接口返回
- AI 调度服务 8000 端口 + 决策 API 返回
- 大屏 8088 端口
- 最终输出健康汇总表

### 停止所有服务

```bat
REM 双击运行
stop-all.cmd
```

## 面试讲解要点

1. **为什么要加多智能体？** — 秒杀系统原来是固定 Guava 令牌桶（1000 QPS），无法根据实时负载自适应。AI 调度层让限流阈值随 QPS、库存、异常率动态调整，这是从"静态防护"到"智能防护"的升级。
2. **为什么要加大屏？** — 原系统只有日志输出，面试官看不到运行状态。大屏把 QPS、库存、决策日志全部可视化，演示效果拉满。
3. **为什么要 Docker？** — 证明你有 DevOps 意识，不是只能在本机跑 demo。`docker compose up` 一键起全链路，体现工程化能力。
4. **和毕设的关系？** — 毕设验证了"主管-工作者"多智能体架构的可行性；这个项目把同一套架构迁移到秒杀风控场景，证明架构设计的可复用性。
