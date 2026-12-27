---
title: "ods_ops.jet_yushu_aws_mail_message"
type: table
status: draft
domain: shared
mcp_tool: query_dw_ops
tags:
  - table
  - ods-ops
  - workmail
sources:
  - "用户提供的 SHOW CREATE TABLE 结果（2026-10-12）"
  - "用户提供的 M01-M04 与 X01 查询结果（2026-10-12）"
  - "jet-voice 源码范围排查 commit 1eb2bea（2026-10-13，未发现邮件采集实现）"
owner:
  business: "待确认"
  data: "待确认"
last_updated: 2026-10-13
---

# ods_ops.jet_yushu_aws_mail_message

## 表用途

这张表保存 AWS WorkMail 邮件明细，适合查看邮箱和文件夹的数据量、邮件接收时间、采集时间、主题与正文完整性，以及 IMAP 主键和 `message_id` 的重复情况。

不适合在没有额外字段或映射关系时回答用户、CRM case、贷款流程或客户声音平台明细的关联问题。邮件主题和正文可能包含敏感信息，默认不应直接展示。

## 数据来源

- MCP 路由：`query_dw_ops`
- 真实 schema/table：`ods_ops.jet_yushu_aws_mail_message`
- 表注释：`AWS WorkMail 原始邮件`
- 2026-10-13 排查 `jet-voice` commit `1eb2bea`，未发现本表、AWS WorkMail、IMAP 邮件采集或 Voice 与邮件映射的实现。该结果只能说明此仓库不负责或未包含相关逻辑，不能证明系统其他仓库不存在实现或两张表不存在业务关系。
- 刷新频率、邮箱业务归属、文件夹移动规则和历史回补策略：待 owner 确认。
- Schema 观测日期：2026-10-12。

## Entity Grain

- 技术唯一键：`uid_validity + uid + mailbox_key`。
- 按 IMAP 定义，可把一行技术上理解为某邮箱、某 `UIDVALIDITY` 下的一个 `UID` 记录；是否完整等价于一封业务邮件仍需采集开发确认。
- `folder_name` 与 `folder_hash` 描述当次记录中的文件夹信息。邮件是否会移动、移动后是更新原行还是形成其他记录，尚未确认。
- 2026-10-12 的检查中未发现技术唯一键重复。

## 核心字段

| 字段 | 类型 | 当前可确认的含义 | 注意事项 |
|---|---|---|---|
| `uid_validity` | bigint | IMAP UIDVALIDITY | 技术唯一键组成部分 |
| `uid` | bigint | IMAP UID | 技术唯一键组成部分 |
| `mailbox_key` | varchar(512) | 邮箱标识 | 可能属于敏感或内部标识，不在 Wiki 保存原值 |
| `folder_hash` | char(255) | 文件夹名称 SHA-256 | 可用于稳定分组，不应反推原始名称 |
| `folder_name` | varchar(2048) | IMAP 文件夹名称 | 文件夹会否移动及其业务状态含义待确认 |
| `message_id` | varchar(3992) | 邮件 Message-ID | 可为空，也可能跨文件夹重复；不能作为本表技术主键 |
| `received_at` | datetime | 邮件接收时间 | 字段时区待确认 |
| `subject` | text | 邮件主题 | 可能含敏感信息，默认不直接输出 |
| `body_text` | text | 字段注释称为掩码后的纯文本正文 | 注释不能证明实际数据已全部正确脱敏，需安全与采集方确认 |
| `fetched_at` | datetime | 抓取时间 | DDL 带自动更新时间定义，更新触发条件待确认 |

## 时点画像

> 证据类型：数据快照。查询在 2026-10-12 分多次执行，并非同一数据库原子快照；数据库会话时区和字段时间语义尚未确认。后续查询已经出现比早期截图更晚的 `fetched_at`，证明该表在查询期间仍持续变化。

- M01 查询时总行数 39,246，不同邮箱 1 个、不同文件夹 35 个、不同非空 `message_id` 39,114 个。
- `received_at` 范围：2026-01-07 10:56:23 至 2026-10-12 04:35:24；当次无空 `received_at`。
- M01 查询时 `fetched_at` 范围：2026-10-09 15:11:36 至 2026-10-12 05:23:40。之后执行的 M02 已出现 2026-10-12 05:32:48，因此不同查询不能合并成一个严格同刻快照。
- 当次观测到空 `message_id` 63 条、空主题 4,555 条。截图边缘的空正文数量未取得可完整复核的原始结果，本页不记录该数值。
- 技术唯一键重复组为 0；按 `message_id` 有 67 组重复，共 69 条额外重复行；24 个 `message_id` 出现在多个文件夹，未发现跨邮箱的 `message_id`。
- 平均抓取延迟 9,822,001.98 秒，最小 79 秒，最大 23,944,779 秒；当次无负延迟。较长延迟可能来自历史回补，但原因尚未确认。
- 主题平均长度 23.57，最大长度 255；正文平均长度 768.39，最大长度 21,446。

### 文件夹快照

M02 当次观测到 35 个文件夹，包含以下类型：

- 月份归档的已发送邮件，例如 `Sent Items/INVIATE MARZO`、`INVIATE SETTEMBRE`。
- 月份归档的已处理收件箱，例如 `INBOX/GESTITE/GESTITE SETTEMBRE`、`GESTITE LUGLIO`。
- 业务分类文件夹，例如 `INBOX/DOPPIE O GIA' RISPOSTE`、`INBOX/NON INERENTI`、`INBOX/RISPOSTE SEGNALAZIONI`、`INBOX/APERTURA TKT FABRICK`。
- 系统文件夹，例如 `INBOX`、`Sent Items`、`Deleted Items`、`Junk E-mail`、`Drafts`。

文件夹名称和行数会变化，也可能受人工移动影响。未经邮箱业务 owner 确认，不能把文件夹名称直接解释为邮件在接收时刻的业务状态。

## 标准过滤与卫生条件

- 邮件量和业务日期分析建议限制 `received_at`；采集时效分析使用 `fetched_at`。
- 本表无分区信息，查询必须带有界时间范围并限制返回行数，避免无界扫描。
- 默认不查询或展示 `mailbox_key`、`subject`、`body_text` 原值；优先做计数、长度、空值和分类聚合。
- 使用 `message_id` 去重或关联前，必须显式处理空值、同一 ID 多行及跨文件夹重复。
- 时间字段的时区尚未确认。跨系统关联或按自然日汇总前必须先确认数据库会话时区和字段时区。
- 文件夹枚举应实时查询；本页列出的名称只作 2026-10-12 数据画像参考。

## 何时用 / 何时不用

- 用：WorkMail 邮件量、文件夹分布、接收和抓取时效、主题和正文完整性、IMAP 主键及 Message-ID 质量检查。
- 不用：直接按 `message_id` 统计唯一邮件数而不处理空值和重复。
- 不用：把文件夹名称直接当作接收当时的业务状态或完整流程节点。
- 不用：直接关联客户声音、CRM case 或用户，除非取得经 owner 确认的映射字段或中间表。

## 跨表关联边界

2026-10-12 使用标准化后的 `jet_voice_voice_item.external_item_id = jet_yushu_aws_mail_message.message_id` 精确匹配时，五个平台的匹配数均为 0。该结果只否定这一候选关联键，不能证明两张表不存在其他业务关系。

## 示例 SQL 边界

下面只用于近 7 天的邮件文件夹聚合，不返回邮箱、主题或正文原值。`NOW()` 用于记录执行时刻，结果仍需同时注明数据库会话时区：

```sql
SELECT
    NOW() AS observed_at,
    folder_name,
    COUNT(*) AS mail_rows,
    COUNT(DISTINCT NULLIF(TRIM(message_id), '')) AS message_id_num,
    MAX(fetched_at) AS data_max_fetched_at
FROM ods_ops.jet_yushu_aws_mail_message
WHERE received_at >= DATE_SUB(CURDATE(), INTERVAL 7 DAY)
GROUP BY folder_name
ORDER BY mail_rows DESC
LIMIT 100;
```

## 待确认事项

- 邮箱的业务归属、文件夹的正式业务含义与移动规则。
- 空或重复 `message_id` 的预期处理方式。
- `body_text` 的实际脱敏范围、失败兜底和合规验证。
- `fetched_at` 的自动更新触发条件，以及两个时间字段的时区。
- 数据刷新频率、历史回补策略、保留周期和 SLA。
- 与用户、CRM case、工单和客户声音表的正式关联方式。
- 承载 WorkMail/IMAP 采集与 ODS 同步的实际代码仓库和任务配置。

## Owner

- 业务 owner：待确认。
- 数据 owner：待确认。
- 最近证据日期：2026-10-13（DDL、数据质量查询及 `jet-voice` 代码范围排查，非 owner 签字确认）。

## 关联连接

- [[表字典]]
- [[ods_ops.jet_voice_voice_item]]
- [[SQL风格与性能护栏]]
- [[docs/wiki/standards/table-template|表 Wiki 模板]]
