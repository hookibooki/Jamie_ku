-- 重建模板。用经核实的贴源事件、字段、业务日期和事件枚举替换 __...__。
-- 第 1 步先按原始事件分组，确认三类都有数据，且单行符合一次点击的计数口径。
WITH eligible AS (
    SELECT
        DATE(__BUSINESS_TIME__) AS business_date,
        __EVENT_TYPE__ AS event_type
    FROM __EVENT_SOURCE__
    WHERE __BUSINESS_TIME__ >= '__START_INCLUSIVE__'
      AND __BUSINESS_TIME__ < '__END_EXCLUSIVE__'
      AND __EVENT_TYPE__ IN ('__HOME_CTA__', '__CALCULATOR_CTA_A__', '__CALCULATOR_CTA_B__')
), day_counts AS (
    SELECT
        business_date,
        SUM(CASE WHEN event_type = '__HOME_CTA__' THEN 1 ELSE 0 END) AS home_count,
        SUM(CASE WHEN event_type = '__CALCULATOR_CTA_A__' THEN 1 ELSE 0 END) AS calculator_a,
        SUM(CASE WHEN event_type = '__CALCULATOR_CTA_B__' THEN 1 ELSE 0 END) AS calculator_b
    FROM eligible
    GROUP BY business_date
)
SELECT
    business_date,
    home_count,
    calculator_a,
    calculator_b,
    home_count + GREATEST(calculator_a, calculator_b) AS total_cta_clicks
FROM day_counts
ORDER BY business_date DESC;
