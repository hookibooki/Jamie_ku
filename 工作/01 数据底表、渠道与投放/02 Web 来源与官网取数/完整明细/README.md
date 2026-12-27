# dwd_lps_web_source_detail

目标表：`dw_product.dwd_lps_web_source_detail`。来源：`ods_product.jet_lps_lps_web_source`。2026-12-01 生成，仅交付本地 SQL，没有执行线上建表或写入。

## 执行顺序

1. 首次部署执行 `01_create.sql`，使用 CREATE TABLE LIKE 复制现有主表结构，创建空明细表，不复制主表数据。
2. 将 `02_insert.sql` 全文配置到海豚调度的 Doris SQL 节点，每次任务运行执行这份 INSERT。等待 ODS 上游同步完成后运行；同一时间只运行一个实例。
3. 首次执行成功后运行 `03_validate.sql`，核对源表与明细表行数。

`02_insert.sql` 是 INSERT OVERWRITE 全量覆盖，不是追加增量。每次扫描全部来源记录；运行耗时和调度周期需在实际环境确认。重复运行不会因追加而产生重复记录。

## 记录范围与清洗规则

- 目标字段及类型对齐当前 `dwd_lps_web_source`，共31列。
- 每条 ODS 记录直接生成一条明细，不做 ROW_NUMBER、设备去重、用户去重或注册时间过滤，不关联注册表。
- 注册前、注册后、未注册、设备号为空、del_flag 非零的源记录均保留。user_no 取源记录原值，不按注册表覆盖，也不会因同设备多用户展开成多条。
- referrer_group、utm_source_new 清洗表达式直接复用现有生产清洗 SQL：非空非 OV 的源分组原样保留，否则按页面编码、PC 前缀及金额后缀回退，最后默认 OV；渠道分类也与现有 SQL 相同。
- 字段清单与现有清洗表一致，不额外引入源表的 app_instance_id、gtag_client_id 等字段。
- DUPLICATE KEY(id) 仅用于排序组织，不按ID合并记录。同一来源ID若在源表对应不同明细，也全部保留。

## 后续维护

明细 INSERT 已接入现有同步入口。在 `C:\Users\Jamie\Desktop\待生产` 执行：

```powershell
python product/sync_referrer_group.py --write
python product/sync_referrer_group.py --check
python product/verify_h5_sql.py
```

页面映射仍维护 `product/referrer_group_rules.json`；明细 INSERT 由现有生产清洗 SQL 的列清洗表达式生成，避免两份规则漂移。上述 Python 命令只处理本地文件，不访问或更新数据库。

31列定义、字段类型及生产副本、分桶配置已参照当前线上主表核对。当前查询入口在显式 DUPLICATE KEY 子句处报解析错误，因此建表文件已改为 CREATE TABLE LIKE，直接继承已核实的主表字段、模型和属性，避开手写该子句。Doris 官方说明见 https://doris.apache.org/docs/3.x/sql-manual/sql-statements/table-and-view/table/CREATE-TABLE/ 的 CREATE TABLE LIKE 部分。该入口对新版建表语句的兼容性仍以实际执行结果为准。

离线样例验证了11条输入全部保留，覆盖注册前/同刻/注册后、同设备多用户、空设备号、删除标记和重复来源ID，且原始用户号及两项字段清洗结果正确；INSERT 的完整查询部分已通过 Doris EXPLAIN。02_insert.sql 和03_validate.sql 本次无需修改。

明细表尚未在线上创建，未执行 CREATE 或 INSERT OVERWRITE，因此建表和装载成功状态须以实际执行结果为准，EXPLAIN 不代表写入或运行性能已验证。03_validate.sql 已用离线样例检查，真实目标表创建前无法在生产验证该查询。行数校验应对齐源数据快照，避免把持续新增造成的时差当作漏数据。
