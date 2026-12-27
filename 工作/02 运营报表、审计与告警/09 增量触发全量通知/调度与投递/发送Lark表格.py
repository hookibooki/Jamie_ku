import base64
import binascii
import json
import time

import requests

url = "把测试群的完整 Webhook 地址粘贴在这里"
encoded_rows = "${loan_rows_b64}"

if not url.startswith("https://"):
    raise SystemExit("请在脚本开头填写测试群的完整 Webhook 地址。")

try:
    rows = json.loads(base64.b64decode(encoded_rows, validate=True))
except (binascii.Error, ValueError):
    raise SystemExit("没有读到有效明细，请检查 SQL 节点的 loan_rows_b64 输出参数。") from None

if not isinstance(rows, list):
    raise SystemExit("明细格式异常，请检查 SQL 节点输出。")


def send_card(title, elements):
    payload = {
        "msg_type": "interactive",
        "card": {
            "config": {"wide_screen_mode": True},
            "header": {"template": "blue", "title": {"tag": "plain_text", "content": title}},
            "elements": elements,
        },
    }
    try:
        response = requests.post(url, json=payload, timeout=15, allow_redirects=False)
    except requests.RequestException as error:
        reason = getattr(error.args[0], "reason", None) if error.args else None
        error_type = type(error).__name__
        if reason is not None:
            error_type += f" / {type(reason).__name__}"
        raise SystemExit(f"Lark 请求失败，类型 {error_type}。") from None
    if response.status_code != 200:
        raise SystemExit(f"Lark 返回 HTTP {response.status_code}。")
    try:
        result = response.json()
    except ValueError:
        raise SystemExit("已收到 HTTP 200，但响应不是 Lark JSON。") from None
    if not isinstance(result, dict):
        raise SystemExit("Lark 返回的 JSON 格式异常。")

    code = result.get("code", result.get("StatusCode"))
    if code != 0:
        raise SystemExit(f"Lark 拒绝发送，返回码 {code}。")


title = f"【测试】降价名单放款明细 · {len(rows)} 笔"
if not rows:
    send_card(title, [{"tag": "div", "text": {"tag": "plain_text", "content": "当前没有符合条件的放款记录。"}}])
else:
    columns = [
        {"name": "user_no", "display_name": "user_no", "data_type": "text"},
        {"name": "sign_time", "display_name": "签约时间", "data_type": "text"},
        {
            "name": "sign_amount",
            "display_name": "签约金额（EUR）",
            "data_type": "text",
            "horizontal_align": "right",
        },
    ]
    rows_per_card = 10
    card_count = (len(rows) + rows_per_card - 1) // rows_per_card
    for start in range(0, len(rows), rows_per_card):
        if start:
            time.sleep(0.25)
        table = {
            "tag": "table",
            "page_size": rows_per_card,
            "header_style": {"background_style": "grey", "bold": True},
            "columns": columns,
            "rows": rows[start:start + rows_per_card],
        }
        card_title = title
        if card_count > 1:
            card_title = f"{title}（{start // rows_per_card + 1}/{card_count}）"
        send_card(card_title, [table])

print(f"测试卡片发送成功，共 {len(rows)} 笔。")
