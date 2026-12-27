-- ============================================================
-- 表名: dw_ops.dws_ops_inbound_call_agg
-- 用途: 由 ods_ops.jet_crm_inbound_call_record 汇总写入多粒度统计表
--       一次 INSERT 同时落 3 个粒度（日×时区 / 日 / 周）
--       比率字段在写入时按分子 / 分母现算
-- 写入方式: INSERT OVERWRITE 原子全量覆盖；成功后替换旧数据，失败时保留旧表
-- ============================================================

INSERT OVERWRITE TABLE dw_ops.dws_ops_inbound_call_agg (
    stat_week, stat_day, stat_zone,
    call_num, customer_num, answer_num, answer_30s_num,
    queue_duration_sum, call_duration_sum,
    avg_queue_duration, answer_30s_rate, avg_call_duration
)
WITH base AS (
    SELECT
        c.mobile_md5                                                    AS mobile_md5,
        DATE(c.call_time)                                               AS stat_day,
        -- 自然周周一：DAYOFWEEK 1=周日 .. 7=周六，故周一偏移 = (DAYOFWEEK+5)%7
        DATE_SUB(DATE(c.call_time),
                 INTERVAL ((DAYOFWEEK(DATE(c.call_time)) + 5) % 7) DAY) AS week_monday,
        -- 每 2 小时一个时段，共 12 个：0:00-2:00 ... 22:00-24:00
        CASE
            WHEN HOUR(c.call_time) < 2  THEN '0:00-2:00'
            WHEN HOUR(c.call_time) < 4  THEN '2:00-4:00'
            WHEN HOUR(c.call_time) < 6  THEN '4:00-6:00'
            WHEN HOUR(c.call_time) < 8  THEN '6:00-8:00'
            WHEN HOUR(c.call_time) < 10 THEN '8:00-10:00'
            WHEN HOUR(c.call_time) < 12 THEN '10:00-12:00'
            WHEN HOUR(c.call_time) < 14 THEN '12:00-14:00'
            WHEN HOUR(c.call_time) < 16 THEN '14:00-16:00'
            WHEN HOUR(c.call_time) < 18 THEN '16:00-18:00'
            WHEN HOUR(c.call_time) < 20 THEN '18:00-20:00'
            WHEN HOUR(c.call_time) < 22 THEN '20:00-22:00'
            ELSE '22:00-24:00'
        END                                                            AS stat_zone,
        c.queue_duration                                                AS queue_duration,
        c.call_duration                                                 AS call_duration,
        -- 接通：call_duration > 0
        CASE WHEN c.call_duration > 0 THEN 1 ELSE 0 END                 AS answer_flag,
        -- 30秒内接听：接通 且 排队时长 0 <= 时长 <= 30 秒
        CASE WHEN c.call_duration > 0
              AND c.queue_duration >= 0
              AND c.queue_duration <= 30 THEN 1 ELSE 0 END              AS answer_30s_flag
    FROM ods_ops.jet_crm_inbound_call_record c
    WHERE c.del_flag = 0
      AND c.call_time IS NOT NULL
),
base_ext AS (
    SELECT
        b.*,
        -- 自然周标签：周一 ~ 周日，格式如 2026.9.07-2026.9.13
        CONCAT(
            YEAR(b.week_monday), '.', MONTH(b.week_monday), '.', LPAD(DAY(b.week_monday), 2, '0'),
            '-',
            YEAR(DATE_ADD(b.week_monday, INTERVAL 6 DAY)), '.',
            MONTH(DATE_ADD(b.week_monday, INTERVAL 6 DAY)), '.',
            LPAD(DAY(DATE_ADD(b.week_monday, INTERVAL 6 DAY)), 2, '0')
        ) AS stat_week
    FROM base b
),
-- 三个粒度分别聚合出分子 / 分母（不含比率）
agg AS (
    -- 粒度1：日 × 时区（每个时区的用户拨打量 = call_num）
    SELECT
        e.stat_week,
        DATE_FORMAT(e.stat_day, '%Y-%m-%d')     AS stat_day,
        e.stat_zone,
        COUNT(*)                                AS call_num,
        COUNT(DISTINCT NULLIF(e.mobile_md5, '')) AS customer_num,
        SUM(e.answer_flag)                      AS answer_num,
        SUM(e.answer_30s_flag)                  AS answer_30s_num,
        -- 源表 queue_duration/call_duration 可空，组内全 NULL 时 SUM 结果为 NULL，
        -- 目标列 NOT NULL，严格模式下会被过滤，故统一 COALESCE 兜底为 0
        COALESCE(SUM(e.queue_duration), 0)      AS queue_duration_sum,
        COALESCE(SUM(e.call_duration), 0)       AS call_duration_sum
    FROM base_ext e
    GROUP BY e.stat_week, e.stat_day, e.stat_zone


)
SELECT
    a.stat_week,
    a.stat_day,
    a.stat_zone,
    a.call_num,
    a.customer_num,
    a.answer_num,
    a.answer_30s_num,
    a.queue_duration_sum,
    a.call_duration_sum,
    -- 比率字段：分母为 0 时结果为 NULL，目标列 NOT NULL，统一兜底为 0
    IFNULL(ROUND(CAST(a.queue_duration_sum AS DECIMAL(18,4)) / NULLIF(a.call_num, 0), 2), 0)   AS avg_queue_duration,
    IFNULL(ROUND(CAST(a.answer_30s_num      AS DECIMAL(18,4)) / NULLIF(a.call_num, 0), 3), 0)  AS answer_30s_rate,
    IFNULL(ROUND(CAST(a.call_duration_sum   AS DECIMAL(18,4)) / NULLIF(a.answer_num, 0), 2), 0) AS avg_call_duration
FROM agg a;
