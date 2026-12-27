-- 重建模板，每个 SQL 片段独立执行。替换表名、时间和字段占位符。
SHOW CREATE TABLE __FIRST_ODS_TABLE__;
SHOW CREATE TABLE __SECOND_ODS_TABLE__;

-- 表一。列出每天记录量及关键字段缺失量。
SELECT
    DATE(__FIRST_BUSINESS_TIME__) AS business_date,
    COUNT(*) AS row_count,
    SUM(CASE WHEN __FIRST_KEY__ IS NULL THEN 1 ELSE 0 END) AS null_keys
FROM __FIRST_ODS_TABLE__
WHERE __FIRST_BUSINESS_TIME__ >= '__START_INCLUSIVE__'
  AND __FIRST_BUSINESS_TIME__ < '__END_EXCLUSIVE__'
GROUP BY DATE(__FIRST_BUSINESS_TIME__)
ORDER BY business_date DESC;

-- 表二。核查状态分布，语义须与负责人确认。
SELECT __SECOND_STATUS__ AS observed_status, COUNT(*) AS row_count
FROM __SECOND_ODS_TABLE__
WHERE __SECOND_BUSINESS_TIME__ >= '__START_INCLUSIVE__'
  AND __SECOND_BUSINESS_TIME__ < '__END_EXCLUSIVE__'
GROUP BY __SECOND_STATUS__
ORDER BY row_count DESC;

-- 两张表分别运行一次。替换成各自假设的完整业务键。
-- 查询只返回重复键组数和最大行数。
SELECT COUNT(*) AS repeated_groups, MAX(row_count) AS max_rows_per_key
FROM (
    SELECT COUNT(*) AS row_count
    FROM __ODS_TABLE__
    WHERE __BUSINESS_TIME__ >= '__START_INCLUSIVE__'
      AND __BUSINESS_TIME__ < '__END_EXCLUSIVE__'
      AND __BUSINESS_KEY__ IS NOT NULL
    GROUP BY __BUSINESS_KEY__
    HAVING COUNT(*) > 1
) AS duplicates;
