# -*- coding: utf-8 -*-
"""
智能调度服务 (AI Scheduler)
==========================

职责：
  1. 轮询 Java 秒杀后端 /seckill/metrics/dashboard 实时指标
  2. 基于"主管-工作者"多智能体协作模式（LangGraph StateGraph 思想）做出自适应决策：
     - 主管 Agent：综合 QPS、库存剩余率、异常率三个信号，选择下一步策略
     - 工作者 Agent：限流调整 / 风控拉黑 / 库存告警 / 维持现状
  3. 暴露 /ai/decision 接口给 Vue3 大屏展示决策日志

设计说明（与毕设多智能体架构一脉相承）：
  - 主管节点：读取共享状态 -> 意图分类 -> 选择工作者
  - 工作者节点：只执行单一职责，返回结构化结果
  - 共享状态：用 dict 模拟 LangGraph 的 State，所有节点读写同一份

  生产环境可直接把本文件中的状态机替换为真正的 LangGraph StateGraph：
      from langgraph import StateGraph, END
      graph = StateGraph(dict)
      graph.add_node("supervisor", supervisor_node)
      graph.add_node("rate_worker", rate_worker_node)
      ...
"""

import asyncio
import time
from typing import TypedDict, List, Dict, Any, Optional

import httpx
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel

# ============================================================
# 配置
# ============================================================
import os

JAVA_METRICS_URL = os.getenv(
    "JAVA_METRICS_URL",
    "http://localhost:8080/seckill/metrics/dashboard",
)
POLL_INTERVAL_SEC = float(os.getenv("POLL_INTERVAL_SEC", "5"))

# ============================================================
# 共享状态（模拟 LangGraph State）
# ============================================================
class SchedulerState(TypedDict, total=False):
    # 从 Java 端拉到的原始快照
    snapshot: Dict[str, Any]
    # 主管节点分类结果
    intent: str           # "normal" | "high_qps" | "low_stock" | "high_exception"
    # 工作者节点返回
    action: str           # "maintain" | "tighten_rate" | "loosen_rate" | "block_ip" | "alert_stock"
    target_rate_qps: int  # 建议的限流阈值
    reasoning: str        # 决策依据（用于大屏展示）
    decision_log: List[Dict[str, Any]]

# 全局共享状态实例（原型中单实例即可；多实例时可外置 Redis）
state: SchedulerState = {
    "snapshot": {},
    "intent": "normal",
    "action": "maintain",
    "target_rate_qps": 1000,
    "reasoning": "服务启动中，等待首次 metrics 拉取",
    "decision_log": [],
}

# ============================================================
# 节点定义（模仿 LangGraph 的 node 函数）
# ============================================================
def supervisor_node(st: SchedulerState) -> SchedulerState:
    """主管 Agent：读取指标 -> 分类意图 -> 选择工作者"""
    snap = st.get("snapshot", {})
    qps = float(snap.get("qps", 0) or 0)
    stock_pct = float(snap.get("stockPercent", -1) or -1)
    exc_rate = float(snap.get("exceptionRate", 0) or 0)

    # 优先级：异常 > 低库存 > 高 QPS > 正常
    if exc_rate > 1.0:
        st["intent"] = "high_exception"
        st["reasoning"] = f"异常率 {exc_rate}% > 1% 阈值，触发风控工作者"
    elif stock_pct >= 0 and stock_pct < 10:
        st["intent"] = "low_stock"
        st["reasoning"] = f"库存剩余率 {stock_pct}% < 10%，触发库存告警工作者"
    elif qps > 200:
        st["intent"] = "high_qps"
        st["reasoning"] = f"实时 QPS {qps} 接近压测上限，触发限流调整工作者"
    else:
        st["intent"] = "normal"
        st["reasoning"] = f"QPS={qps}, 库存={stock_pct}%, 异常={exc_rate}%，状态健康"
    return st


def rate_worker_node(st: SchedulerState) -> SchedulerState:
    """限流调整工作者：根据 QPS 动态调整令牌桶阈值"""
    qps = float(st["snapshot"].get("qps", 0) or 0)
    current = st.get("target_rate_qps", 1000)
    if qps > 250:
        # 高 QPS 时收紧，保护后端
        st["target_rate_qps"] = max(300, int(current * 0.8))
        st["action"] = "tighten_rate"
        st["reasoning"] += f"；限流阈值 {current} -> {st['target_rate_qps']} QPS（收紧 20%）"
    elif qps < 80:
        # 低负载时放松，提升吞吐
        st["target_rate_qps"] = min(1000, int(current * 1.1))
        st["action"] = "loosen_rate"
        st["reasoning"] += f"；限流阈值 {current} -> {st['target_rate_qps']} QPS（放松 10%）"
    else:
        st["action"] = "maintain"
    return st


def stock_worker_node(st: SchedulerState) -> SchedulerState:
    """库存告警工作者：低库存时触发告警，建议提前结束"""
    st["action"] = "alert_stock"
    st["reasoning"] += "；建议运营提前预热下一波库存或手动结束本场秒杀"
    return st


def risk_worker_node(st: SchedulerState) -> SchedulerState:
    """风控工作者：异常率过高时建议拉黑可疑 IP"""
    st["action"] = "block_ip"
    st["reasoning"] += "；建议接入风控黑名单，拦截异常请求特征（脚本刷单/重放攻击）"
    return st


def normal_worker_node(st: SchedulerState) -> SchedulerState:
    st["action"] = "maintain"
    return st


# ============================================================
# 路由（模仿 LangGraph 的 conditional_edge）
# ============================================================
WORKER_ROUTER = {
    "high_qps": rate_worker_node,
    "low_stock": stock_worker_node,
    "high_exception": risk_worker_node,
    "normal": normal_worker_node,
}


def run_pipeline(st: SchedulerState) -> SchedulerState:
    """执行一次完整的 主管 -> 工作者 状态图流转"""
    st = supervisor_node(st)
    worker = WORKER_ROUTER.get(st["intent"], normal_worker_node)
    st = worker(st)
    return st


# ============================================================
# FastAPI 应用
# ============================================================
app = FastAPI(title="智能秒杀运营中台 · AI 调度服务", version="1.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


class DecisionResponse(BaseModel):
    timestamp: float
    intent: str
    action: str
    target_rate_qps: int
    reasoning: str
    snapshot: Dict[str, Any]
    recent_log: List[Dict[str, Any]]


@app.get("/health")
def health():
    return {"status": "ok", "service": "ai-scheduler"}


@app.get("/ai/decision", response_model=DecisionResponse)
def get_decision():
    """给 Vue3 大屏调用：返回最新一次智能体决策"""
    return DecisionResponse(
        timestamp=time.time(),
        intent=state.get("intent", "normal"),
        action=state.get("action", "maintain"),
        target_rate_qps=state.get("target_rate_qps", 1000),
        reasoning=state.get("reasoning", ""),
        snapshot=state.get("snapshot", {}),
        recent_log=state.get("decision_log", [])[-20:],
    )


@app.get("/ai/logs")
def get_logs(limit: int = 50):
    return {"count": len(state.get("decision_log", [])), "logs": state.get("decision_log", [])[-limit:]}


# ============================================================
# 后台轮询任务
# ============================================================
async def poll_loop():
    """定时拉取 Java metrics，跑状态图，写决策日志"""
    async with httpx.AsyncClient(timeout=5.0) as client:
        while True:
            try:
                resp = await client.get(JAVA_METRICS_URL)
                resp.raise_for_status()
                data = resp.json()
                state["snapshot"] = data.get("snapshot", {})
                state["history"] = data.get("history", [])

                # 跑一次主管-工作者流转
                new_state = run_pipeline(state.copy())
                state["intent"] = new_state["intent"]
                state["action"] = new_state["action"]
                state["target_rate_qps"] = new_state["target_rate_qps"]
                state["reasoning"] = new_state["reasoning"]

                # 写日志
                log_entry = {
                    "time": time.strftime("%H:%M:%S"),
                    "intent": state["intent"],
                    "action": state["action"],
                    "reasoning": state["reasoning"],
                }
                state.setdefault("decision_log", []).append(log_entry)
                if len(state["decision_log"]) > 100:
                    state["decision_log"] = state["decision_log"][-100:]

                print(f"[AI-Scheduler] {log_entry['time']} | {state['intent']} -> {state['action']} | {state['reasoning']}")
            except Exception as e:
                state["reasoning"] = f"无法连接 Java metrics: {e}"
                print(f"[AI-Scheduler] WARN: {e}")

            await asyncio.sleep(POLL_INTERVAL_SEC)


@app.on_event("startup")
async def startup():
    asyncio.create_task(poll_loop())


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
