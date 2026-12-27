# 模型v1等级与分数：分环境上线说明

- 目标字段：`score_credit_apply_all_Level_v1`（VARCHAR1024）与`score_credit_apply_all_Score_v1`（DECIMAL18,8）。
- 来源：对应环境`ods_market[环境后缀].jet_mos_mos_user_model_feature`；model_code=score_credit_apply_all、model_version=v1、del_flag=0。
- 等级键MarketLevel，分数键MarketScore，均取feature_value；每用户每键按COALESCE(updated_time,created_time)、created_time、id倒序取最新，缺失/空值为-1，不回退旧行或v2；非法分数另查质量。
- 生产、环境1、环境3没有补件源表：目标83列，用户级DWD16张，不含OB补件两列和对应源表依赖。
- 环境2具备补件源表：目标85列、DWD17张，保留状态原码和INT天数完整逻辑。
- 旧5个模型等级不再维护；物理旧列可暂留，两个INSERT均显式指定目标列。清理在执行语句中可选，避免强制改动现存视图依赖。
- 本次不修改任何视图。旧视图/报表若仍使用旧字段，应单独协调，不能认为“不使用”就是不存在。
- 各环境执行语句.sql内有实时结构查询，以及直接DDL、历史计数/入队和回源核对；不再另建一次性文件。
- 顺序：暂停工作流→查实际进度→只补缺失/改旧名→属性验收→发布prepare/DWD/INSERT/refresh四个节点→先计数再历史入队→完整主流程→回源验收。
- 生产与环境1库名相同但连接不同；环境2/3后缀_stg2/_stg3。保留各文件现有副本配置，不凭目录名改动用户已有属性。
- 本地文件更新不是数据库DDL、海豚发布或回填已完成的证据；这些均未由本次操作执行。

## 关联连接

- [生产执行语句](执行语句.sql)
- [字段来源](生产宽表字段来源与加工链路说明.md)
- [DWD节点](5分钟dwd.sql)
- [INSERT节点](5分钟insert.sql)
