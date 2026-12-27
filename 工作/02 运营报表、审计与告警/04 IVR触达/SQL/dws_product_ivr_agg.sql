-- ============================================================
-- 表名: dws_ops_ivr_agg
-- 描述: IVR触达聚合统计表，按 stat_day + cohort_day + tag 汇总
--       cohort_day: T0 / T2 / T7 / T14 / T30 / Tn（截至当前收口日整体累计）
--       仅保留分子分母指标，删除所有比率字段
-- 数据来源: ods_ops.jet_crm_ivr_reach_record
--           ods_product.jet_lps_lps_flow_credit
--           ods_product.jet_lps_lps_flow_drawdown
--           ods_ops.jet_crm_user_tag_assignment
--           dw_product.view_user_tag_rule
-- ============================================================

-- ===================== 〇、前置查询：MKT2 最早记录的创建时间 =====================
-- 以下 SQL 执行一次即可，获取的时间 a 作为后续 INSERT 的过滤条件
/*
SELECT MIN(created_time) AS mkt2_min_time
FROM ods_ops.jet_crm_user_tag_assignment
WHERE tag_code LIKE '%MKT2%';
*/


-- ===================== 一、创表语句 =====================
CREATE TABLE dw_ops.dws_ops_ivr_agg (
    stat_day                VARCHAR(20)     DEFAULT NULL          COMMENT '用户首次触达基准日',
    cohort_day              VARCHAR(8)      DEFAULT NULL          COMMENT '累计窗口(T0/T2/T7/T14/T30/Tn)',
    tag_code                VARCHAR(256)    DEFAULT NULL          COMMENT '用户标签编码',
    tag_name                VARCHAR(256)    DEFAULT NULL          COMMENT '用户标签名称',

    -- 分子分母明细
    send_num                BIGINT          NOT NULL DEFAULT 0    COMMENT '发送量',
    call_num                BIGINT          NOT NULL DEFAULT 0    COMMENT '呼叫量',
    answer_num              BIGINT          NOT NULL DEFAULT 0    COMMENT '已接通用户数',
    play_finish_num         BIGINT          NOT NULL DEFAULT 0    COMMENT '已完播用户数',
    credit_finish_num       BIGINT          NOT NULL DEFAULT 0    COMMENT '授信成功/完件用户数',
    credit_approved_num     BIGINT          NOT NULL DEFAULT 0    COMMENT '授信通过用户数',
    sign_num                BIGINT          NOT NULL DEFAULT 0    COMMENT '已签约用户数',
    total_call_num          BIGINT          NOT NULL DEFAULT 0    COMMENT '呼叫日志条数不去重',
    total_duration          BIGINT          NOT NULL DEFAULT 0    COMMENT '接通用户播放时长总和(秒)',

    etl_time                DATETIME        DEFAULT CURRENT_TIMESTAMP COMMENT 'ETL时间'
) ENGINE=OLAP
UNIQUE KEY(stat_day, cohort_day, tag_code, tag_name)
COMMENT 'IVR触达聚合统计表'
DISTRIBUTED BY HASH(stat_day) BUCKETS 10
PROPERTIES (
    "replication_num" = "1"
);


-- ===================== 二、海豚调度 INSERT 语句 =====================
INSERT INTO dw_ops.dws_ops_ivr_agg (
    stat_day, cohort_day, tag_code, tag_name,
    send_num, call_num,
    answer_num, play_finish_num, credit_finish_num,
    credit_approved_num, sign_num, total_call_num, total_duration
)
WITH
-- Step 1: MKT2 最早记录的创建时间（阈值 a）
mkt2_threshold AS (
    SELECT MIN(created_time) AS cutoff_time
    FROM ods_ops.jet_crm_user_tag_assignment
    WHERE tag_code LIKE '%MKT2%'
),
-- Step 2: 用户标签（标签表作为主表，仅取 MKT2 最早时间之后的记录），关联 view_user_tag_rule 得到 tag_name
user_tags AS (
    SELECT
        t.user_no,
        t.tag_code,
        r.tag_name,
        DATE(MIN(t.created_time)) AS tag_date
    FROM ods_ops.jet_crm_user_tag_assignment t
    INNER JOIN mkt2_threshold m ON t.created_time >= m.cutoff_time
    LEFT  JOIN dw_product.view_user_tag_rule r ON t.tag_code = r.tag_code
    WHERE r.tag_name IS NOT NULL
      AND r.tag_name <> ''
    GROUP BY t.user_no, t.tag_code, r.tag_name
),
-- Step 3: 标签用户中每个人首次IVR触达日期
user_first_send AS (
    SELECT
        tg.user_no,
        MIN(DATE(i.send_time)) AS first_send_date
    FROM user_tags tg
    INNER JOIN ods_ops.jet_crm_ivr_reach_record i
        ON tg.user_no COLLATE utf8mb4_unicode_ci = i.user_no COLLATE utf8mb4_unicode_ci
    WHERE i.del_flag = 0
      AND i.send_status = 'SENT'
      AND i.send_time IS NOT NULL
    GROUP BY tg.user_no
),
-- Step 4: IVR 单日明细，cohort_day_num = 距首次触达的天数（不设上界，由后续 JOIN 条件过滤）
ivr_base AS (
    SELECT
        i.user_no,
        f.first_send_date                                       AS stat_date,
        DATEDIFF(DATE(i.send_time), f.first_send_date)          AS cohort_day_num,
        i.call_time,
        i.call_result,
        i.duration
    FROM ods_ops.jet_crm_ivr_reach_record i
    INNER JOIN user_first_send f ON i.user_no COLLATE utf8mb4_unicode_ci = f.user_no COLLATE utf8mb4_unicode_ci
    WHERE i.del_flag = 0
      AND i.send_status = 'SENT'
      AND i.send_time IS NOT NULL
      AND DATEDIFF(DATE(i.send_time), f.first_send_date) >= 0
),
-- Step 5: 固定累计窗口 T0 / T2 / T7 / T14 / T30
cohort_days AS (
    SELECT 0  AS cohort_day_num
    UNION ALL SELECT 2
    UNION ALL SELECT 7
    UNION ALL SELECT 14
    UNION ALL SELECT 30
),
-- Step 6: 授信用户（完件 = 授信成功，即授信表去重 user_no）
credit_all AS (
    SELECT DISTINCT user_no
    FROM ods_product.jet_lps_lps_flow_credit
),
-- Step 7: 授信通过用户（credit_status = 'A'）
credit_approved AS (
    SELECT DISTINCT user_no
    FROM ods_product.jet_lps_lps_flow_credit
    WHERE credit_status = 'A'
),
-- Step 8: 已签约用户（contact_sign_time 非空）
signed_users AS (
    SELECT DISTINCT user_no
    FROM ods_product.jet_lps_lps_flow_drawdown
    WHERE contact_sign_time IS NOT NULL
),

-- Step 9a: 固定窗口（T0/T2/T7/T14/T30）的展开明细
main_flat_fixed AS (
    SELECT
        f.first_send_date                        AS grp_stat_date,
        d.cohort_day_num                         AS grp_cohort_num,
        tg.tag_code,
        tg.tag_name,
        v.user_no,
        v.call_time,
        v.call_result,
        v.duration,
        c.user_no                                AS credit_user_no,
        ca.user_no                               AS credit_approved_user_no,
        s.user_no                                AS sign_user_no
    FROM user_tags tg
    INNER JOIN user_first_send   f  ON tg.user_no COLLATE utf8mb4_unicode_ci = f.user_no  COLLATE utf8mb4_unicode_ci
    CROSS JOIN cohort_days       d
    LEFT JOIN ivr_base           v  ON tg.user_no COLLATE utf8mb4_unicode_ci = v.user_no  COLLATE utf8mb4_unicode_ci
                                     AND v.cohort_day_num <= d.cohort_day_num
    LEFT JOIN credit_all      c  ON tg.user_no COLLATE utf8mb4_unicode_ci = c.user_no  COLLATE utf8mb4_unicode_ci
    LEFT JOIN credit_approved ca ON tg.user_no COLLATE utf8mb4_unicode_ci = ca.user_no COLLATE utf8mb4_unicode_ci
    LEFT JOIN signed_users    s  ON tg.user_no COLLATE utf8mb4_unicode_ci = s.user_no  COLLATE utf8mb4_unicode_ci
),

-- Step 9b: Tn 窗口（截至当前收口日整体累计）的展开明细
main_flat_tn AS (
    SELECT
        f.first_send_date                        AS grp_stat_date,
        tg.tag_code,
        tg.tag_name,
        v.user_no,
        v.call_time,
        v.call_result,
        v.duration,
        c.user_no                                AS credit_user_no,
        ca.user_no                               AS credit_approved_user_no,
        s.user_no                                AS sign_user_no
    FROM user_tags tg
    INNER JOIN user_first_send   f  ON tg.user_no COLLATE utf8mb4_unicode_ci = f.user_no  COLLATE utf8mb4_unicode_ci
    LEFT JOIN ivr_base           v  ON tg.user_no COLLATE utf8mb4_unicode_ci = v.user_no  COLLATE utf8mb4_unicode_ci
                                     AND v.cohort_day_num <= DATEDIFF(CURRENT_DATE(), f.first_send_date)
    LEFT JOIN credit_all      c  ON tg.user_no COLLATE utf8mb4_unicode_ci = c.user_no  COLLATE utf8mb4_unicode_ci
    LEFT JOIN credit_approved ca ON tg.user_no COLLATE utf8mb4_unicode_ci = ca.user_no COLLATE utf8mb4_unicode_ci
    LEFT JOIN signed_users    s  ON tg.user_no COLLATE utf8mb4_unicode_ci = s.user_no  COLLATE utf8mb4_unicode_ci
),

-- Step 10a: 固定窗口聚合
agg_fixed AS (
    SELECT
        DATE_FORMAT(f.grp_stat_date, '%Y-%m-%d')                        AS stat_day,
        CONCAT('T', f.grp_cohort_num)                                   AS cohort_day,
        f.tag_code,
        f.tag_name,
        COUNT(DISTINCT f.user_no)                                       AS send_num,
        COUNT(DISTINCT CASE WHEN f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS call_num,
        COUNT(DISTINCT CASE WHEN f.call_result IN ('SUCCESS', 'COMPLETED')
                              AND f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS answer_num,
        COUNT(DISTINCT CASE WHEN f.call_result = 'COMPLETED'
                              AND f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS play_finish_num,
        COUNT(DISTINCT f.credit_user_no)                                AS credit_finish_num,
        COUNT(DISTINCT f.credit_approved_user_no)                       AS credit_approved_num,
        COUNT(DISTINCT f.sign_user_no)                                  AS sign_num,
        SUM(CASE WHEN f.call_time IS NOT NULL THEN 1 ELSE 0 END)        AS total_call_num,
        SUM(CASE WHEN f.call_result IN ('SUCCESS', 'COMPLETED')
                  AND f.call_time IS NOT NULL
                 THEN f.duration ELSE 0 END)                             AS total_duration
    FROM main_flat_fixed f
    WHERE f.grp_cohort_num <= DATEDIFF(CURRENT_DATE(), f.grp_stat_date)   -- 仅保留已到达的窗口
    GROUP BY f.grp_stat_date, f.grp_cohort_num, f.tag_code, f.tag_name
),

-- Step 10b: Tn 窗口聚合
agg_tn AS (
    SELECT
        DATE_FORMAT(f.grp_stat_date, '%Y-%m-%d')                        AS stat_day,
        'Tn'                                                            AS cohort_day,
        f.tag_code,
        f.tag_name,
        COUNT(DISTINCT f.user_no)                                       AS send_num,
        COUNT(DISTINCT CASE WHEN f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS call_num,
        COUNT(DISTINCT CASE WHEN f.call_result IN ('SUCCESS', 'COMPLETED')
                              AND f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS answer_num,
        COUNT(DISTINCT CASE WHEN f.call_result = 'COMPLETED'
                              AND f.call_time IS NOT NULL
                             THEN f.user_no END)                        AS play_finish_num,
        COUNT(DISTINCT f.credit_user_no)                                AS credit_finish_num,
        COUNT(DISTINCT f.credit_approved_user_no)                       AS credit_approved_num,
        COUNT(DISTINCT f.sign_user_no)                                  AS sign_num,
        SUM(CASE WHEN f.call_time IS NOT NULL THEN 1 ELSE 0 END)        AS total_call_num,
        SUM(CASE WHEN f.call_result IN ('SUCCESS', 'COMPLETED')
                  AND f.call_time IS NOT NULL
                 THEN f.duration ELSE 0 END)                             AS total_duration
    FROM main_flat_tn f
    GROUP BY f.grp_stat_date, f.tag_code, f.tag_name
)

-- UNION ALL 合并固定窗口 + Tn
SELECT * FROM agg_fixed
UNION ALL
SELECT * FROM agg_tn;


-- ===================== 三、BI 查询语句（含周/月维度） =====================
SELECT
    CONCAT(YEAR(t.stat_day), 'M', MONTH(t.stat_day)) AS stat_month,
    CONCAT(YEAR(t.stat_day), 'M', MONTH(t.stat_day), 'W',
           CEIL(DAY(t.stat_day) / 7))                AS stat_week,
    t.stat_day,
    t.cohort_day,
    t.tag_code,
    t.tag_name,
    t.send_num,
    t.call_num,
    t.answer_num,
    t.play_finish_num,
    t.credit_finish_num,
    t.credit_approved_num,
    t.sign_num,
    t.total_call_num,
    t.total_duration
FROM dw_ops.dws_ops_ivr_agg t
ORDER BY t.stat_day, t.cohort_day, t.tag_code, t.tag_name;
