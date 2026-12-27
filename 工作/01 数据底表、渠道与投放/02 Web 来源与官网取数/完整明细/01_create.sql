-- 首次建表执行一次：复制现有主表结构，创建空的明细表，不复制主表数据。
-- 当前查询入口在原生 DUPLICATE KEY 子句报解析错误，因此改用 LIKE 结构复制。
-- 已核对主表为 DUPLICATE 模型，共31列；本语句继承其字段、模型和表属性。
-- 成功后执行 02_insert.sql，从 ODS 全量装载每条来源记录。
CREATE TABLE IF NOT EXISTS dw_product.dwd_lps_web_source_detail
LIKE dw_product.dwd_lps_web_source;
