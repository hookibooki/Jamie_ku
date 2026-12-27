-- 重建模板。在有两侧只读访问权限且可以联合查询时使用。
-- 两个来源要先统一业务时区、事件映射、重复事件规则，排除测试流量。
-- 若数据源不能联合查询，以相同日期和事件分别运行两个 CTE，再对照同一组键。
WITH first_side AS (
    SELECT DATE(__FIRST_BUSINESS_TIME__) AS business_date, COUNT(*) AS volume
    FROM __FIRST_SOURCE__
    WHERE __FIRST_BUSINESS_TIME__ >= '__START_INCLUSIVE__'
      AND __FIRST_BUSINESS_TIME__ < '__END_EXCLUSIVE__'
      AND __FIRST_EVENT_TYPE__ = '__FIRST_TYPE__'
    GROUP BY DATE(__FIRST_BUSINESS_TIME__)
), second_side AS (
    SELECT DATE(__SECOND_BUSINESS_TIME__) AS business_date, COUNT(*) AS volume
    FROM __SECOND_SOURCE__
    WHERE __SECOND_BUSINESS_TIME__ >= '__START_INCLUSIVE__'
      AND __SECOND_BUSINESS_TIME__ < '__END_EXCLUSIVE__'
      AND __SECOND_EVENT_TYPE__ = '__SECOND_TYPE__'
    GROUP BY DATE(__SECOND_BUSINESS_TIME__)
)
SELECT
    COALESCE(a.business_date, b.business_date) AS business_date,
    a.volume AS first_count,
    b.volume AS second_count,
    CASE WHEN a.volume IS NOT NULL AND b.volume IS NOT NULL
         THEN a.volume - b.volume END AS signed_difference,
    CASE WHEN b.volume > 0 AND a.volume IS NOT NULL
         THEN 1.0 * (a.volume - b.volume) / b.volume END AS relative_difference,
    CASE WHEN a.business_date IS NULL THEN 'missing_first'
         WHEN b.business_date IS NULL THEN 'missing_second'
         ELSE 'both_present' END AS source_status
FROM first_side a
FULL OUTER JOIN second_side b ON a.business_date = b.business_date
ORDER BY business_date DESC;
