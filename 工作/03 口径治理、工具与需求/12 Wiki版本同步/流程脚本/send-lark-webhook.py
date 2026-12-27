"""Deliver verified Wiki reports through a user-configured custom bot webhook."""
import argparse
import base64
import hashlib
import hmac
import json
import os
import re
import time
from repo_time import rome_iso
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

ROOT = Path(__file__).resolve().parent
LIMIT = 18000  # Headroom below the documented 20 KB limit, including signature.


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))


def encoded(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def save(path, value):
    temp = path.with_suffix(path.suffix + ".next")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(temp, path)


def now():
    return rome_iso()


def safe_text(value):
    # Report content must not turn into executable mention-all markup.
    return re.sub(r"<\s*at\b", "&lt;at", str(value), flags=re.IGNORECASE)


def card(title, elements, keyword):
    return {"msg_type": "interactive", "card": {
        "config": {"wide_screen_mode": True},
        "header": {"template": "blue", "title": {"tag": "plain_text", "content": keyword + " · " + title}},
        "elements": elements}}


def table(rows):
    columns = [("page", "Wiki 页面及动作", "180px"), ("summary", "完善后的主要变化", "280px"),
               ("source", "对应代码改动位置", "280px"), ("version", "源码版本/打版依据", "280px"),
               ("date", "Wiki 更新日期", "120px")]
    return {"tag": "table", "page_size": 5, "row_height": "high", "freeze_first_column": True,
            "columns": [{"name": key, "display_name": name, "width": width, "data_type": "text",
                         "vertical_align": "top"} for key, name, width in columns], "rows": rows}


def build_link_payloads(run_dir, keyword, result):
    publication = read_json(run_dir / 'published-links.json')
    sha = publication.get('reportCommitSha', '')
    if (not re.fullmatch(r'[a-f0-9]{40}', sha)
            or publication.get('remoteVerifiedSha') != sha
            or publication.get('wikiCommitSha') != result['wikiCommitSha']):
        raise ValueError('Two report links require a separately verified report publication')
    urls = []
    for kind in ('technical', 'business'):
        url = publication.get(kind, '')
        parsed = urlsplit(url)
        expected = '/ai/jet-data-knowledge/-/blob/' + sha + '/docs/raw/04-reports/wiki-sync/'
        if (parsed.scheme != 'https' or parsed.netloc != 'git.eurodigi.tech'
                or parsed.query or parsed.fragment or not parsed.path.startswith(expected)
                or not parsed.path.endswith('/' + kind + '.md')):
            raise ValueError('Report links must point to the verified private knowledge repository revision')
        urls.append(url)
    if len(set(urls)) != 2:
        raise ValueError('Two distinct report links are required')
    content = (f"核对时间：{result.get('completedAt', '未记录')}\n\n"
               f"[【技术查验报告已生成，点击查看】]({urls[0]})\n\n"
               f"[【业务变化对照表已生成，点击查看】]({urls[1]})\n\n"
               '需有知识库 GitLab 访问权限。源码核对不等于生产验收，实际打版未核实的项目已在报告注明。')
    payload = card('本轮同步报告 · ' + result['wikiCommitSha'][:8],
                   [{'tag': 'markdown', 'content': content}], keyword)
    if len(encoded(payload)) > LIMIT:
        raise ValueError('Link card exceeds payload limit')
    return [payload]


def build_payloads(run_dir, keyword, links=False):
    result = read_json(run_dir / "result.json")
    sha = result.get("wikiCommitSha", "")
    if not re.fullmatch(r"[a-f0-9]{40}", sha) or result.get("remoteVerifiedSha") != sha:
        raise ValueError("Report has no independently verified Wiki push")
    if links:
        return sha, build_link_payloads(run_dir, keyword, result)
    business = read_json(run_dir / "business-changes.json")
    fields = ("action", "wikiPage", "summary", "sourceLocations", "sourceVersions", "wikiUpdatedAt")
    if not isinstance(business, list) or not business or any(
            not all(isinstance(row.get(f), str) and row[f].strip() for f in fields) for row in business):
        raise ValueError("A complete non-empty business change table is required")
    technical = safe_text((run_dir / "report.md").read_text(encoding="utf-8-sig"))
    if re.search(r"(?<![A-Za-z0-9])[A-Za-z]:[\\/]|/open-apis/bot/v2/hook/|(?:api_key|access_token|password)\s*[:=]\s*\S+", technical, re.I):
        raise ValueError("Technical report contains a local path or potential credential")
    prefix = (f"数据核对时间：{result.get('completedAt', '未记录')}\n"
              f"[已验证 Wiki 提交 {sha[:8]}](https://git.eurodigi.tech/ai/jet-data-knowledge/-/commit/{sha})\n"
              "技术校验不等于生产部署或业务验收；实际打版未核实的说明保留。\n\n")
    payloads, buf = [], ""
    # Keep the complete technical record; split by UTF-8 payload bytes, never truncate.
    for char in prefix + technical:
        candidate = card("技术查验", [{"tag": "markdown", "content": buf + char}], keyword)
        if len(encoded(candidate)) > LIMIT:
            payloads.append(card("技术查验", [{"tag": "markdown", "content": buf}], keyword))
            buf = char
        else:
            buf += char
    if buf:
        payloads.append(card("技术查验", [{"tag": "markdown", "content": buf}], keyword))
    batch = []
    for item in business:
        row = dict(zip(("page", "summary", "source", "version", "date"), map(safe_text, (
            item['action'] + "：" + item['wikiPage'], item['summary'], item['sourceLocations'],
            item['sourceVersions'], item['wikiUpdatedAt']))))
        candidate = card("业务变化对照表", [table(batch + [row])], keyword)
        if len(encoded(candidate)) > LIMIT:
            if not batch:
                raise ValueError("One business row exceeds the payload limit; split it explicitly")
            payloads.append(card("业务变化对照表", [table(batch)], keyword))
            batch = []
        batch.append(row)
        if len(encoded(card("业务变化对照表", [table(batch)], keyword))) > LIMIT:
            raise ValueError("One business row exceeds the payload limit; split it explicitly")
    payloads.append(card("业务变化对照表", [table(batch)], keyword))
    for index, payload in enumerate(payloads, 1):
        payload["card"]["header"]["title"]["content"] += f" ({index}/{len(payloads)}) · {sha[:8]}"
        if len(encoded(payload)) > 19000:
            raise ValueError("Final payload exceeds the conservative size limit")
        if re.search(r"(?<![A-Za-z0-9])[A-Za-z]:[\\/]|/open-apis/bot/v2/hook/|(?:api_key|access_token|password)\s*[:=]\s*\S+", json.dumps(payload, ensure_ascii=False), re.I):
            raise ValueError("Report payload contains a local path or potential credential")
    return sha, payloads


def signed(payload, secret, timestamp=None):
    result = dict(payload)
    if secret:
        stamp = str(int(time.time()) if timestamp is None else timestamp)
        key = (stamp + "\n" + secret).encode("utf-8")
        result.update(timestamp=stamp, sign=base64.b64encode(
            hmac.new(key, b"", digestmod=hashlib.sha256).digest()).decode("ascii"))
    return result


def validate_url(url):
    parsed = urlsplit(url)
    if (parsed.scheme != "https" or parsed.hostname not in {"open.larksuite.com", "open.feishu.cn"}
            or parsed.username or parsed.password or parsed.query or parsed.fragment
            or parsed.port not in (None, 443)
            or not re.fullmatch(r"/open-apis/bot/v2/hook/[A-Za-z0-9_-]+", parsed.path)):
        raise ValueError("Configure a genuine HTTPS Lark/Feishu custom bot webhook locally")


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def post(url, payload):
    req = Request(url, data=encoded(payload), headers={"Content-Type": "application/json; charset=utf-8"}, method="POST")
    with build_opener(NoRedirect()).open(req, timeout=30) as response:
        return json.loads(response.read(65536).decode("utf-8"))


def deliver(run_dir, config_path, ledger_path, send=False, export_dir=None, links=False):
    config = read_json(config_path)
    keyword = config.get("keyword", "Wiki同步查验")
    if not isinstance(keyword, str) or len(keyword) > 100:
        raise ValueError("Bot keyword must be a string of at most 100 characters")
    sha, payloads = build_payloads(run_dir, keyword, links)
    if export_dir:
        export_dir.mkdir(parents=True, exist_ok=True)
        for n, payload in enumerate(payloads, 1):
            save(export_dir / f"card-{n:02}.json", payload)
    if not send:
        return {"status": "dry_run", "parts": len(payloads), "bytes": [len(encoded(p)) for p in payloads],
                "wikiCommitSha": sha, "networkRequests": 0}
    url = os.environ.get("LARK_WEBHOOK_URL") or config.get("webhookUrl", "")
    secret = os.environ.get("LARK_WEBHOOK_SECRET") or config.get("signingSecret", "")
    validate_url(url)
    group = config.get("groupName", "")
    if not group:
        raise ValueError("A user-confirmed target group name is required")
    # The bot cannot read group identity. Its webhook/group association is supplied by the user.
    lock = ledger_path.with_suffix(".lock")
    with lock.open("x", encoding="utf-8"):
        pass
    try:
        ledger = read_json(ledger_path)
        if ledger.get("target", {}).get("groupName") != group:
            raise ValueError("Webhook config group must match the authorized ledger target")
        key = sha + ":" + group
        items = ledger.setdefault("deliveries", [])
        entry = next((v for v in items if v.get("key") == key), None)
        plan = hashlib.sha256(encoded(payloads)).hexdigest()
        if entry and entry.get("status") == "sent":
            return {"status": "already_sent", "wikiCommitSha": sha, "networkRequests": 0}
        if entry and (entry.get("planSha256") != plan or any(
                p.get("status") in {"sending", "unknown"} for p in entry.get("parts", []))):
            raise ValueError("Previous delivery is uncertain or its plan changed; inspect before retrying")
        if not entry:
            entry = {"key": key, "wikiCommitSha": sha, "groupName": group, "planSha256": plan,
                     "transport": "custom_bot_webhook", "status": "prepared",
                     "parts": [{"index": n, "status": "pending"} for n in range(len(payloads))]}
            items.append(entry)
        for index, payload in enumerate(payloads):
            part = entry["parts"][index]
            if part["status"] == "sent":
                continue
            part.update(status="sending", attemptedAt=now())
            entry["status"] = "sending"
            save(ledger_path, ledger)
            try:
                response = post(url, signed(payload, secret))
                code = response.get("code", response.get("StatusCode"))
                if type(code) is not int or code != 0:
                    part.update(status="failed", responseCode=code if isinstance(code, int) else None)
                    entry["status"] = "failed"
                    save(ledger_path, ledger)
                    raise ValueError("Lark rejected a report part; inspect bot keyword/signature/IP/schema configuration")
            except ValueError:
                if part["status"] == "sending":
                    part["status"] = entry["status"] = "unknown"
                    save(ledger_path, ledger)
                raise
            except Exception as error:
                # A timeout/5xx could happen after the server accepted the post; never auto-repeat it.
                cause = getattr(error, "reason", error)
                error_number = getattr(cause, "errno", None)
                network_denied = isinstance(cause, OSError) and error_number in (13, 10013)
                definite_rejection = network_denied or (isinstance(error, HTTPError) and 400 <= error.code < 500)
                part["transportError"] = {"class": type(error).__name__, "causeClass": type(cause).__name__,
                                          "errno": error_number, "connectDenied": network_denied}
                part["status"] = entry["status"] = "failed" if definite_rejection else "unknown"
                save(ledger_path, ledger)
                raise RuntimeError("Webhook delivery failed or is uncertain; URL and secrets suppressed") from None
            part.update(status="sent", sentAt=now(), responseCode=0)
            save(ledger_path, ledger)
            if index + 1 < len(payloads):
                time.sleep(1)
        entry.update(status="sent", sentAt=now())
        ledger["status"] = "last_delivery_sent"
        ledger["pending"] = [v for v in ledger.get("pending", []) if v.get("wikiCommitSha") != sha]
        save(ledger_path, ledger)
        return {"status": "sent", "parts": len(payloads), "wikiCommitSha": sha}
    finally:
        lock.unlink()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--run-dir", type=Path, required=True)
    parser.add_argument("--config", type=Path, default=ROOT / ".secrets/lark-webhook.json")
    parser.add_argument("--ledger", type=Path, default=ROOT / "lark-delivery.json")
    parser.add_argument("--export-dir", type=Path)
    parser.add_argument("--send", action="store_true", help="Send using the locally configured bot; default is offline preview")
    parser.add_argument("--links", action="store_true", help="Send exactly two separately published report links")
    args = parser.parse_args()
    try:
        print(json.dumps(deliver(args.run_dir, args.config, args.ledger, args.send, args.export_dir, args.links), ensure_ascii=True))
    except (ValueError, RuntimeError, FileNotFoundError, FileExistsError) as error:
        print(json.dumps({"status": "not_sent_or_incomplete", "error": str(error)}, ensure_ascii=True))
        raise SystemExit(1)
