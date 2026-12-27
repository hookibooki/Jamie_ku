# dws_product_user_tag_wide 生产字段有效性监控方案

## 1. 方案定位

- 目标：验证生产宽表 `dw_product.dws_product_user_tag_wide` 每个字段是否按"环境一当前SQL"（即本目录 8 个独立SQL文件）的口径，从对应原表正确提取、加工并写入。
- 监控SQL完全复现宽表当前业务排序、CASE转换、43210封顶、COALESCE默认值和汇总条件；为规避 Doris 4.1.0 窗口函数少用户问题，最新/最早记录统一使用 MAX/MIN时间→更新时间→id 的确定性关联，不在正式监控模块中使用 ROW_NUMBER。
- 14 张批次 DWD 中间表（`dwd_product_user_tag_*`，含外呼表）只保存当前批次用户，**监控SQL一律直接回查 ODS/DW 源表完整历史**，不读取这14张表。
- 只针对生产环境，不生成环境三版本，不修改现有宽表SQL与业务源表。

## 2. 监控调度与依赖（与生产宽表调度严格串行）

5分钟宽表工作流保持原顺序；半小时监控工作流通过海豚依赖等待最近一次宽表流程成功：

```
5分钟prepare → 5分钟dwd → 5分钟insert → 删除失效用户 → 5分钟refresh
                                                              ↓
                              半小时字段监控（模块A~L + N）→ finalize
```

每日监控直接接在每日宽表节点后：

```
每日age_tag → 每日rolling_tag → 每日字段监控（模块M + 模块K 7d/15d）→ finalize
```

同一次监控的全部节点必须复用工作流级 `monitor_batch_id`/`monitor_daily_batch_id`；字段节点全部成功后才能执行 finalize。Python只读取带 `__batch_complete__` 的批次。

## 3. 监控范围（scope）

- 5分钟监控：`stg_product_user_tag_changed_user` 中 `batch_time >= NOW()-30分钟` 的用户（即刚被 prepare 物化、刚被 insert/refresh 加工过的用户）。
- 每日监控：`batch_time >= NOW()-24小时` 的用户（天数字段在 age_tag 后检查）；rolling_tag 字段额外覆盖 rolling_tag 的 affected_users（近16天有事件 + 宽表现有非0计数用户）。

## 4. PENDING 规则

满足任一条件该用户计为 PENDING，不参与 MATCH/MISMATCH 判定：

- 宽表 `etl_update_time >= NOW()-15分钟`（宽表行刚刷新）；
- 用户最近 `batch_time >= NOW()-10分钟`（源数据刚变更，处于调度延迟期）。

## 5. 监控状态判定（每个字段、每个用户）

| 状态 | 条件 |
|---|---|
| MATCH | 预期值与宽表值 NULL-safe 相等（含容忍区间内） |
| SOURCE_HAS_VALUE_WIDE_NULL | 按口径源表有值，宽表为 NULL |
| VALUE_MISMATCH | 双方有值但不同（超过容忍区间） |
| WIDE_HAS_VALUE_SOURCE_NULL | 按口径源表应为空，宽表仍有旧值 |
| USER_NOT_IN_WIDE | 在监控scope内且用户主表 del_flag=0，但宽表无此行 |
| USER_NOT_IN_BASE | 业务源表近24小时有该用户，但用户主表不存在或 del_flag≠0 |
| PENDING | 见第4节 |

NULL、空字符串、'N'、0、'N/A' 全程视为不同值，仅用 `<=>`（NULL-safe 等于）判定，不做任何归一化。

## 6. 容忍区间（避免时间漂移误报）

| 字段类别 | 容忍区间 | 原因 |
|---|---|---|
| 分钟字段（refresh维护的7个 + insert计算的分钟字段） | 差值 ≤ 15 分钟 | refresh 每5分钟执行，监控与调度有时间差 |
| 天数字段（每日模块M 7个） | 差值 ≤ 1 天 | age_tag 每日执行一次 |
| app_open_cnt_7d/15d | 宽表值落在最近1天内所有可能滚动窗口的计数上下界内 | 仅每日 rolling_tag 后检查，允许1天时效误差 |
| 枚举/字符串/金额/时间戳字段 | 完全相等 | 源数据与宽表读取同一份数据 |

## 6.5 连续异常确认规则（抑制瞬时调度时差误报）

监控表中的 monitor_status 是**单批次**判定。为避免"各表调度间短暂时差"导致的一次性误报打扰，报警与汇报层（海豚报警接入、定时汇报任务）按以下规则收敛：

- 同一字段**连续 ≥2 个完整批次**均达到 FAILED → 确认异常并触发Lark；
- WARNING和仅单批次FAILED只留监控表/月报，不主动推群；
- PENDING占比连续3个批次超过50%时，单独作为上游延迟告警；
- **例外**：`USER_NOT_IN_WIDE > 0`、`USER_NOT_IN_BASE` 异常属于严重问题，单批次出现即报警，不适用连续确认降级。

本规则不修改 03~16 号监控 SQL 的单批次判定逻辑。

## 7. 推荐报警阈值
`error_rate = error_cnt / NULLIF(checked - pending, 0)`

| 级别 | 条件 | 动作 |
|---|---|---|
| SUCCESS | error_cnt = 0 | 不报警 |
| WARNING | 0 < error_cnt 且 error_rate < 1% 且 error_cnt < 50 | 监控表与月报留痕，不主动推群 |
| FAILED | 普通字段 error_cnt ≥ 50 或 error_rate ≥ 1%；重点字段 error_cnt ≥ 10 或 error_rate ≥ 0.5% | 连续2个完整批次后推送Lark |

`app_open_cnt_7d`、`app_open_cnt_15d` 采用两层容差：先允许最多1天的计算时点误差（以最近1天内所有可能滚动窗口的交集计数为下界、并集计数为上界，宽表值落在闭区间内即视为一致）；过滤后剩余异常率达到1%才判FAILED，低于1%记为WARNING且不主动推群，不使用普通字段的绝对数量阈值。

用户存在性检查（模块N）：`user_not_in_wide_count > 0` 直接 FAILED；`user_not_in_base_count > 100` WARNING。

## 8. 只能每日检查的字段清单（勿放入5分钟监控）

以下字段随时间自然增长、仅由每日节点校正，5分钟检查会产生时间漂移误报：

| 字段 | 每日维护节点 |
|---|---|
| reg_to_comp_day | 每日age_tag |
| reg_to_now_days | 每日age_tag（insert也写，但日漂移仅每日校正） |
| kyc_to_now_days | 每日age_tag |
| credit_pass_days | 每日age_tag |
| credit_to_loanstart_day | 每日age_tag |
| confirm_to_loan_start_day | 每日age_tag |
| credit_to_sign_day | 每日age_tag |
| app_open_cnt_7d | 每日rolling_tag |
| app_open_cnt_15d | 每日rolling_tag |

## 9. 口径确认中发现的两个节点间差异（已按现行SQL处理，未做修改）

1. `credit_to_loanstart_minutes`：insert 计算时不判断 `credit_status='A'`，refresh 计算时判断。**监控采用 refresh 口径**（生产最终状态由 refresh 决定）。
2. `credit_to_sign_day`：insert 条件为 `credit_status='A' AND appr_finished_time IS NOT NULL AND signed_draw_count=0`；age_tag 条件为 `credit_status='A' AND credit_pass_time IS NOT NULL AND loan_sign_time IS NULL`。**每日监控采用 age_tag 口径**（每日节点覆盖写入）。

## 10. 已知口径边界（需知悉）

1. 模块E（授信）对"无任何授信记录"的用户不生成预期行（insert口径中此类用户各字段为NULL，宽表同样为NULL，通常一致）；若需检测"宽表有授信值但源表已无记录"的极端情况，可另行做周度全量抽查。
2. 模块M 天数字段、模块K2 计数字段的预期值依赖宽表自身字段（与 age_tag/rolling_tag 一致），验证的是"每日节点是否正确执行"，不是源表重算。
3. `user_no`、`etl_update_time` 不做值监控（前者由模块N存在性检查覆盖，后者仅用于PENDING判定）。

## 11. 文件清单

| 文件 | 内容 |
|---|---|
| 01_字段血缘与监控口径表.md | 全字段血缘（80字段） |
| 02_监控表DDL.sql | dws_product_user_tag_wide_monitor 建表 |
| 03~16 模块SQL | 分模块 INSERT 监控结果SQL |
| 17_异常用户明细查询.sql | 明细排查 |
| 18_字段历史监控趋势.sql | 趋势 |
| 19_单用户排查SQL.sql | 指定 user_no 排查 |
| 20_海豚调度节点配置说明.md | DolphinScheduler 配置 |
| 21_monitor_批次完成标记.sql | 5分钟/每日完整批次标记，供Python只读取完整结果 |
