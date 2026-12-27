"""生产宽表字段监控定时汇报。

只读取带 ``__batch_complete__`` 标记的完整批次；普通字段连续两个完整批次
达到 FAILED 阈值才推送 Lark。监控批次不完整、数据过期、宽表缺用户等严重问题
单批次立即告警。

所有连接信息通过海豚环境变量注入，禁止在脚本中保存生产密码和 webhook。
"""

import datetime
import os
from collections import defaultdict
from zoneinfo import ZoneInfo

import pymysql
import requests


SHANGHAI = ZoneInfo("Asia/Shanghai")
MONITOR_TABLE = "dws_product_user_tag_wide_monitor"
COMPLETE_FIELD = "__batch_complete__"
FIVE_MIN_EXPECTED_FIELDS = 70
DAILY_EXPECTED_FIELDS = 9
FIVE_MIN_FRESHNESS_MINUTES = 45
DAILY_FRESHNESS_MINUTES = 30 * 60

KEY_FIELDS = {
    "confirm_to_loan_start_minutes",
    "credit_to_loanstart_minutes",
    "credit_line",
    "credit_confirm_amount",
    "loan_sign_time",
    "loan_sign_num",
    "current_loan_status",
    "credit_status",
    "frozen_amount",
    "available_amount",
    "risk_score_CM",
    "monthly_income",
}

# 滚动窗口字段先在SQL中吸收最多1天的计算时点误差；剩余差异只按1%异常率告警，
# 不使用普通字段“异常数不少于50”的绝对数量阈值。
RATE_ONLY_FIELDS = {"app_open_cnt_7d", "app_open_cnt_15d"}

# 仅当Dolphin环境变量无法由运维配置时，才在海豚节点脚本中填写本字典。
# 桌面/代码库文件保持空值，严禁提交生产密码与Webhook。
MANUAL_CONFIG = {
    "MONITOR_DORIS_HOST": "",
    "MONITOR_DORIS_PORT": "29030",
    "MONITOR_DORIS_USER": "",
    "MONITOR_DORIS_PASSWORD": "",
    "MONITOR_DORIS_DATABASE": "dw_product",
    "MONITOR_WEBHOOK_URL": "",
    "MONITOR_REPORT_DIR": "/tmp/monitor_reports",
}


def setting(name, default=None, required=False):
    """优先读取Worker环境变量，其次读取节点脚本中的私有配置。"""
    value = os.getenv(name) or MANUAL_CONFIG.get(name)
    if not value:
        value = default
    if required and not value:
        raise RuntimeError(f"缺少配置：{name}")
    return value


DORIS = {
    "host": setting("MONITOR_DORIS_HOST", required=True),
    "port": int(setting("MONITOR_DORIS_PORT", "29030")),
    "user": setting("MONITOR_DORIS_USER", required=True),
    "password": setting("MONITOR_DORIS_PASSWORD", required=True),
    "database": setting("MONITOR_DORIS_DATABASE", "dw_product"),
    "charset": "utf8mb4",
    "connect_timeout": 10,
    "read_timeout": 120,
    "write_timeout": 30,
}

REPORT_DIR = setting("MONITOR_REPORT_DIR", "/tmp/monitor_reports")
WEBHOOK_URL = setting("MONITOR_WEBHOOK_URL", "").strip()


def error_count(row):
    return sum(
        int(row.get(name) or 0)
        for name in (
            "value_mismatch_count",
            "source_has_value_wide_null_count",
            "wide_has_value_source_null_count",
            "user_not_in_wide_count",
        )
    )


def error_rate(row):
    denominator = int(row.get("checked_user_count") or 0) - int(row.get("pending_count") or 0)
    return error_count(row) / denominator if denominator > 0 else 0.0


def calculated_level(row):
    if row.get("field_name") == COMPLETE_FIELD:
        return row.get("monitor_status") or "FAILED"
    if int(row.get("user_not_in_wide_count") or 0) > 0:
        return "FAILED"
    count = error_count(row)
    if count == 0:
        return "SUCCESS"
    if row.get("field_name") in RATE_ONLY_FIELDS:
        return "FAILED" if error_rate(row) >= 0.01 else "WARNING"
    count_limit = 10 if row.get("field_name") in KEY_FIELDS else 50
    rate_limit = 0.005 if row.get("field_name") in KEY_FIELDS else 0.01
    if count >= count_limit or error_rate(row) >= rate_limit:
        return "FAILED"
    return "WARNING"


def fetch_recent_complete_batches(conn, suffix, limit=3):
    sql = f"""
        SELECT batch_id, monitor_time, monitor_status, error_message,
               TIMESTAMPDIFF(MINUTE, monitor_time, NOW()) AS age_minutes
        FROM {MONITOR_TABLE}
        WHERE field_name = %s
          AND batch_id LIKE %s
        ORDER BY monitor_time DESC, batch_id DESC
        LIMIT {int(limit)}
    """
    with conn.cursor() as cur:
        cur.execute(sql, (COMPLETE_FIELD, f"%{suffix}"))
        cols = [item[0] for item in cur.description]
        return [dict(zip(cols, row)) for row in cur.fetchall()]


def fetch_batch_rows(conn, batch_ids):
    if not batch_ids:
        return []
    placeholders = ",".join(["%s"] * len(batch_ids))
    sql = f"""
        SELECT field_name, batch_id, checked_user_count, match_count, match_rate,
               value_mismatch_count, source_has_value_wide_null_count,
               wide_has_value_source_null_count, user_not_in_wide_count,
               user_not_in_base_count, pending_count, monitor_status,
               monitor_time, sample_error_user_nos, error_message
        FROM {MONITOR_TABLE}
        WHERE batch_id IN ({placeholders})
        ORDER BY monitor_time, batch_id, field_name
    """
    with conn.cursor() as cur:
        cur.execute(sql, tuple(batch_ids))
        cols = [item[0] for item in cur.description]
        return [dict(zip(cols, row)) for row in cur.fetchall()]


def load_monitor_data():
    conn = pymysql.connect(**DORIS)
    try:
        five_markers = fetch_recent_complete_batches(conn, "_5m")
        daily_markers = fetch_recent_complete_batches(conn, "_daily")
        ids = [row["batch_id"] for row in five_markers + daily_markers]
        rows = fetch_batch_rows(conn, ids)
        return five_markers, daily_markers, rows
    finally:
        conn.close()


def meta_alert(name, message, batch_id="-"):
    return {
        "field_name": name,
        "batch_id": batch_id,
        "monitor_status": "FAILED",
        "checked_user_count": 0,
        "pending_count": 0,
        "value_mismatch_count": 0,
        "source_has_value_wide_null_count": 0,
        "wide_has_value_source_null_count": 0,
        "user_not_in_wide_count": 0,
        "user_not_in_base_count": 0,
        "sample_error_user_nos": "-",
        "error_message": message,
        "calculated_level": "FAILED",
        "alert_reason": message,
    }


def analyze_markers(five_markers, daily_markers):
    alerts = []
    for label, markers, expected, freshness in (
        ("5分钟监控", five_markers, FIVE_MIN_EXPECTED_FIELDS, FIVE_MIN_FRESHNESS_MINUTES),
        ("每日监控", daily_markers, DAILY_EXPECTED_FIELDS, DAILY_FRESHNESS_MINUTES),
    ):
        if not markers:
            alerts.append(meta_alert(f"__{label}_missing__", f"没有找到{label}完整批次"))
            continue
        latest = markers[0]
        if int(latest.get("age_minutes") or 0) > freshness:
            alerts.append(
                meta_alert(
                    f"__{label}_stale__",
                    f"{label}最近完整批次已超过{freshness}分钟，当前为{latest['age_minutes']}分钟",
                    latest["batch_id"],
                )
            )
        if latest.get("monitor_status") != "SUCCESS":
            alerts.append(
                meta_alert(
                    f"__{label}_incomplete__",
                    latest.get("error_message") or f"{label}字段数量不完整，期望{expected}",
                    latest["batch_id"],
                )
            )
    return alerts


def analyze_fields(rows, five_markers, daily_markers):
    batch_order = {
        row["batch_id"]: index
        for markers in (five_markers, daily_markers)
        for index, row in enumerate(markers)
    }
    by_field = defaultdict(list)
    for row in rows:
        if row["field_name"] == COMPLETE_FIELD:
            continue
        row["calculated_level"] = calculated_level(row)
        by_field[row["field_name"]].append(row)

    alerts = []
    for field, history in by_field.items():
        history.sort(key=lambda row: batch_order.get(row["batch_id"], 999))
        latest = history[0]
        if int(latest.get("user_not_in_wide_count") or 0) > 0:
            latest["alert_reason"] = "有效用户未写入宽表"
            alerts.append(latest)
            continue
        if latest["calculated_level"] == "FAILED" and len(history) >= 2:
            previous = history[1]
            if previous["calculated_level"] == "FAILED":
                latest["alert_reason"] = "连续两个完整批次超过阈值"
                alerts.append(latest)
        if len(history) >= 3:
            ratios = []
            for item in history[:3]:
                checked = int(item.get("checked_user_count") or 0)
                ratios.append((int(item.get("pending_count") or 0) / checked) if checked else 0)
            if all(ratio > 0.5 for ratio in ratios):
                delay = dict(latest)
                delay["field_name"] = f"{field}__upstream_delay"
                delay["alert_reason"] = "PENDING占比连续三个批次超过50%"
                delay["calculated_level"] = "FAILED"
                alerts.append(delay)
    return alerts


def append_report(alerts, five_markers, daily_markers):
    now = datetime.datetime.now(SHANGHAI)
    os.makedirs(REPORT_DIR, exist_ok=True)
    path = os.path.join(REPORT_DIR, f"{now:%Y-%m}.md")
    if not os.path.exists(path):
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(
                f"# {now:%Y-%m} 生产宽表字段监控月报\n\n"
                "| 上海时间 | 状态 | 告警项数 | 最新5分钟批次 | 最新每日批次 |\n"
                "|---|---:|---:|---|---|\n"
            )
    five_id = five_markers[0]["batch_id"] if five_markers else "-"
    daily_id = daily_markers[0]["batch_id"] if daily_markers else "-"
    status = "FAILED" if alerts else "NORMAL"
    with open(path, "a", encoding="utf-8") as handle:
        handle.write(f"| {now:%m-%d %H:%M} | {status} | {len(alerts)} | {five_id} | {daily_id} |\n")
        for row in alerts:
            handle.write(
                f"\n- **{row['field_name']}**：{row.get('alert_reason', '-')}；"
                f"批次 `{row.get('batch_id', '-')}`；异常计数 {error_count(row)}；"
                f"异常率 {error_rate(row):.2%}；样例 {row.get('sample_error_user_nos') or '-'}\n"
            )
    return path


def build_text(alerts):
    now = datetime.datetime.now(SHANGHAI)
    lines = [f"【生产宽表监控告警】{now:%m-%d %H:%M}（上海时间）", f"异常项：{len(alerts)}"]
    for row in alerts[:20]:
        lines.append(
            f"- {row['field_name']} | {row.get('batch_id', '-')} | {row.get('alert_reason', '-')} | "
            f"异常{error_count(row)} | 异常率{error_rate(row):.2%} | "
            f"样例:{row.get('sample_error_user_nos') or '-'}"
        )
    if len(alerts) > 20:
        lines.append(f"其余{len(alerts) - 20}项请查看监控表或月报。")
    return {"msg_type": "text", "content": {"text": "\n".join(lines)}}


def push(alerts):
    if not alerts:
        return
    if not WEBHOOK_URL:
        raise RuntimeError("存在监控告警，但未配置 MONITOR_WEBHOOK_URL")
    response = requests.post(WEBHOOK_URL, json=build_text(alerts), timeout=15)
    response.raise_for_status()
    try:
        payload = response.json()
    except ValueError as exc:
        raise RuntimeError(f"Lark webhook返回非JSON：{response.text[:200]}") from exc
    if payload.get("code") not in (0, None):
        raise RuntimeError(f"Lark webhook推送失败：{payload}")


def main():
    five_markers, daily_markers, rows = load_monitor_data()
    alerts = analyze_markers(five_markers, daily_markers)
    alerts.extend(analyze_fields(rows, five_markers, daily_markers))
    report = append_report(alerts, five_markers, daily_markers)
    push(alerts)
    print(f"OK: alerts={len(alerts)}, report={report}")


if __name__ == "__main__":
    main()
