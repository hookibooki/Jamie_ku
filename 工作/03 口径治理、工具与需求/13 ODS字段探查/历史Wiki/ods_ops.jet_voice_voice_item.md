---
title: "ods_ops.jet_voice_voice_item"
type: table
status: draft
domain: shared
mcp_tool: query_dw_ops
tags:
  - table
  - ods-ops
  - customer-voice
sources:
  - "用户提供的 SHOW CREATE TABLE 结果（2026-10-12）"
  - "用户提供的 V01-V05 与 X01 查询结果（2026-10-12）"
  - "jet-voice 源码 commit 1eb2bea（2026-10-10）"
owner:
  business: "待确认"
  data: "待确认"
last_updated: 2026-10-13
---

# ods_ops.jet_voice_voice_item

## 表用途

这张表保存从外部平台采集的客户声音明细，适合查看平台评论或反馈内容、评分、语言、情感标签，以及平台产生时间和抓取时间。

不适合在没有额外映射关系时回答用户、工单或邮件级问题，也不能用历史快照中的平台值、行数或占比推断永久枚举和长期规模。

## 数据来源

- MCP 路由：`query_dw_ops`
- 真实 schema/table：`ods_ops.jet_voice_voice_item`
- 表注释：`Voice客户声音主表`
- 上游应用：`jet-voice`。源码 commit `1eb2bea` 已用于核对源应用的采集、幂等、评分和调度逻辑。
- 源码能证明源应用的设计与默认配置，不能单独证明当前生产配置或源表到 ODS 的 CDC/ETL 行为。
- 生产刷新频率、采集账号范围、历史回补策略和 ODS 同步方式：待 owner 确认。
- Schema 观测日期：2026-10-12。

## Entity Grain

- 技术唯一键：`id + dt + created_time + del_flag + platform_code`。
- `dt` 是 `date(created_time)` 生成列，表按 `dt` 月分区。
- 2026-10-12 的质量检查中，`id`、`platform_code + channel_account_id + external_item_id` 均未发现重复或跨平台、跨账号冲突。
- 源应用按 `channel_account_id + platform_code + external_item_id + del_flag=0` 查找有效记录：同一外部内容再次抓取时更新原记录，新的 `external_item_id` 才新增记录。因此源应用的业务粒度可定义为“一个渠道账号下、一个平台中的一条外部评价或评论”。
- 用户修改原评论且平台沿用原 `external_item_id` 时，只保留最新内容，不保留修改历史；新增评论或删除后重发若产生新 ID，则新增记录。
- 存在设计差异：源应用查询把 `channel_account_id` 纳入识别条件，但源 MySQL DDL 唯一键仅为 `platform_code + external_item_id + del_flag`。多账号下外部 ID 是否可能冲突，需开发 owner 确认。
- ODS 的技术唯一键与源 MySQL 唯一键不同；源应用的更新是否在 ODS 中表现为覆盖、追加或其他合并方式，仍需核对 CDC/ETL。

## 核心字段

| 字段 | 类型 | 当前可确认的含义 | 注意事项 |
|---|---|---|---|
| `id` | bigint | 表主键 ID | 当次快照中无重复，不代表永久业务约束 |
| `dt` | date | `date(created_time)` 生成的分区字段 | 查询建议同时限制 `dt` 以便分区裁剪 |
| `created_time` | datetime | 记录创建时间 | 与平台内容实际产生时间不是同一字段 |
| `del_flag` | bigint | 删除标识 | 2026-10-12 只观测到 `0`；其他取值和状态变化机制待确认 |
| `platform_code` | varchar(80) | 外部平台代码 | 当次观测值不是合法枚举全集 |
| `channel_account_id` | bigint | 平台渠道账号 ID | 账号业务归属待确认 |
| `external_item_id` | varchar(512) | 平台侧内容 ID；源应用据此识别同一评论 | 当前不能直接与邮件 `message_id` 关联 |
| `external_post_url` | varchar(2048) | 平台内容 URL | 可为空；不要据此推断所有平台均提供 URL |
| `content` | text | 客户声音正文 | 可能含个人信息，默认只做必要的聚合或受控抽样 |
| `content_lang` | varchar(64) | 渠道返回的语言/地区值；为空时可在 AI 生成回复阶段补写检测语言 | App Store 实际写 `territory`，因此该字段不是跨平台统一语言码 |
| `rating` | tinyint | 统一承载 1–5 评分 | Instagram 无评分；Facebook 可能由推荐态映射为 5 或 1，跨平台原始语义不完全相同 |
| `sentiment_code` | varchar(80) | 由 `rating` 确定性映射的情感标签 | 4–5=`positive`、3=`neutral`、1–2=`negative`、无效或空评分=`unknown` |
| `platform_created_time` | datetime | 平台侧内容产生时间 | 源应用按各平台时间字段解析；数据库实际存储时区待确认 |
| `fetched_time` | datetime | 最近一次抓取并写入该记录的时间 | 已有评论每次同步更新此字段；数据库实际存储时区待确认 |
| `created_by` / `updated_time` / `updated_by` | varchar/datetime | 审计字段 | 更新机制待确认 |

## 源应用已确认规则

> 证据类型：`jet-voice` 源码静态核对，commit `1eb2bea`，核对日期 2026-10-13。下列内容描述该版本代码，不等同于生产部署版本、实时配置或 ODS 同步结果。

### 平台范围

源码合法平台集合为 `app_store`、`google_play`、`trustpilot`、`feedaty`、`instagram`、`facebook`。2026-10-12 数据快照中未出现 `facebook`，只能说明该快照没有 Facebook 数据，不能说明代码不支持或生产一定未配置。

### 语言字段来源

| 平台 | `content_lang` 来源 |
|---|---|
| App Store | 直接写评价的 `territory`；这是地区代码而非严格语言代码 |
| Google Play | `reviewerLanguage` |
| Feedaty | `Language` 的首段并转小写 |
| Trustpilot | `language` 并转小写 |
| Instagram / Facebook | 同步时写空 |

AI 生成回复时会对空语言进行检测，并仅在原字段为空时回写检测结果；已有非空值不会被自动规范化。因此 `ITA` 与 `it` 不应静默合并，`ITA` 可由 App Store 地区字段产生。

### 评分与情感

- App Store、Google Play、Feedaty 和 Trustpilot 使用渠道返回的评分。
- Instagram 写空评分。
- Facebook 优先使用直接评分；没有评分时，可将正向推荐映射为 5、负向推荐映射为 1，否则为空。
- 同步写入时统一按评分计算情感：4–5=`positive`、3=`neutral`、1–2=`negative`、其他=`unknown`。

### 同步默认值

- 新建调度记录默认关闭，是否实际运行取决于生产配置。
- Trustpilot 默认间隔 1440 分钟，其他平台默认 60 分钟，失败重试默认 5 分钟。
- 以上是默认值，不是生产 SLA；实际频率需查询生产 `voice_sync_schedule`。
- 应用页面按 `Europe/Rome` 展示评价时间，调度配置默认时区也是 `Europe/Rome`；源码未显式设置 MySQL 会话时区，不能据此判定 ODS datetime 的存储时区。
- 常规读取只取 `del_flag=0`，但该仓库未找到把 `voice_item.del_flag` 改为非 0 的实现，平台删除如何传递仍未确认。

## 当前观测枚举

以下仅是 2026-10-12 查询时的观测值，不是合法枚举定义：

| 字段 | 观测值与行数 |
|---|---|
| `platform_code` | `feedaty` 1025、`trustpilot` 852、`google_play` 139、`app_store` 79、`instagram` 16 |
| `content_lang` | `it` 2005、`ITA` 79、空 16、`en` 5、`es` 2、`pt/de/ro/ar` 各 1 |
| `rating` | `5` 1966、`4` 80、`1` 33、空 16、`3` 10、`2` 6 |
| `sentiment_code` | `positive` 2046、`negative` 39、`unknown` 16、`neutral` 10 |

空语言、空评分和 `unknown` 情感都为 16 条，仅靠汇总结果不能证明它们是同一批记录；但源应用代码已确认空或无效评分映射为 `unknown`。`positive` 是 4 分和 5 分的合计，不应只与 5 分数量比较。

## 时点画像

> 证据类型：数据快照。查询在 2026-10-12 分多次执行，并非同一数据库原子快照；数据库会话时区和字段时间语义尚未确认。以下结果只能说明各查询执行时的数据状态。

- 总行数及不同 `id` 数：2111；当次只观测到 `del_flag=0`。
- `platform_created_time` 范围：2026-01-27 07:53:15 至 2026-10-11 21:56:25。
- `fetched_time` 范围：2026-07-21 03:10:25 至 2026-10-12 02:38:16。
- 空语言 16、空评分 16、空 URL 5；当次无空 `platform_created_time` 和空 `content`。
- 平均抓取延迟 6,139,508.65 秒，最小 6,989 秒，最大 22,271,676 秒；当次无负延迟。较长延迟可能来自历史回补，但原因尚未确认。
- `content` 平均长度 74.13，最大长度 885。
- 按月记录数：2026-07 为 652、2026-08 为 459、2026-09 为 856、2026-10 为 144。2026-10 仅为截至查询时的不完整月份，不能直接与完整月份比较。

## 标准过滤与卫生条件

- 常规有效数据查询建议带 `del_flag = 0`，但删除语义确认前不要据此计算业务删除率。
- 分析客户声音发生时间时使用 `platform_created_time`；分析入库或采集时效时使用 `fetched_time`；按记录创建时间查询时使用 `created_time` 并同步限制 `dt`。
- 源应用页面使用 `Europe/Rome` 展示时间，但数据库和 ODS 字段的实际存储时区尚未确认。跨系统关联或按自然日汇总前必须先确认时区，不要把动态分区的 `Europe/Paris` 配置直接当作所有 datetime 字段的时区定义。
- 内容字段可能包含个人信息，默认不要返回整段 `content`、URL 或可识别个人的信息。
- 平台、语言、评分和情感的值域应实时查询；本页快照只作数据画像参考。

## 何时用 / 何时不用

- 用：外部平台声音量、评分与情感分布、语言质量、平台覆盖、采集时延和内容完整性检查。
- 不用：注册用户、贷款申请、CRM case、邮件线程或工单转化分析，除非先取得经 owner 确认的映射表或业务键。
- 不用：把 `rating=5` 单独等同于全部 `positive`；固定映射中 4 分和 5 分都属于 `positive`。
- 不用：把 `it` 与 `ITA` 静默合并；前者通常是语言，后者可来自 App Store 地区字段，需要先声明清洗规则。

## 跨表关联边界

2026-10-12 使用标准化后的 `external_item_id = message_id` 与 `ods_ops.jet_yushu_aws_mail_message` 精确匹配时，五个平台的匹配数均为 0。该结果只否定这一候选关联键，不能证明两张表不存在其他业务关系。

## 示例 SQL 边界

下面只用于近 30 天平台分布探查。`NOW()` 用于记录执行时刻，结果仍需同时注明数据库会话时区：

```sql
SELECT
    NOW() AS observed_at,
    platform_code,
    COUNT(*) AS item_num,
    MAX(fetched_time) AS data_max_fetched_time
FROM ods_ops.jet_voice_voice_item
WHERE del_flag = 0
  AND dt >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
GROUP BY platform_code
ORDER BY item_num DESC;
```

## 待确认事项

- 源应用查询条件与源 MySQL 唯一键是否应同时包含 `channel_account_id`。
- 源表更新、删除在 ODS 中的 CDC/ETL 合并方式，以及平台删除如何传递到 `del_flag`。
- 数据库、CDC 和 ODS 三层的实际时区；源应用仅确认页面按 `Europe/Rome` 展示。
- 生产启用的平台和渠道账号范围、实际调度配置、历史回补策略、保留周期和 SLA。
- 跨平台评分可比较性的业务边界，尤其是 Facebook 推荐态派生评分。

## Owner

- 业务 owner：待确认。
- 数据 owner：待确认。
- 最近证据日期：2026-10-13（DDL、数据质量查询及 `jet-voice` commit `1eb2bea` 源码核对，非 owner 签字确认）。

## 关联连接

- [[表字典]]
- [[ods_ops.jet_yushu_aws_mail_message]]
- [[SQL风格与性能护栏]]
- [[docs/wiki/standards/table-template|表 Wiki 模板]]
