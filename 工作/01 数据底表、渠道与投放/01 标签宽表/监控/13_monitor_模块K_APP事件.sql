-- =====================================================================
-- 模块K：APP事件（拆成两个调度节点执行）
--   节点K1（5分钟监控）：app_open_time_latest，batch后缀 _5m
--   节点K2（每日监控，rolling_tag 成功后）：app_open_cnt_7d / app_open_cnt_15d，batch后缀 _daily
-- 口径依据：5分钟insert.sql(app_event_one) + 每日rolling_tag.sql
-- 注意：insert 使用4种事件名模式（h5_ + A_前缀），rolling_tag 仅使用 A_ 前缀模式，
--       监控分别按各自节点口径复现。
-- =====================================================================

-- ---------------------------------------------------------------------
-- 节点K1：app_open_time_latest（5分钟）
-- ---------------------------------------------------------------------
INSERT INTO dw_product.dws_product_user_tag_wide_monitor
(monitor_date, batch_id, field_name, monitor_time, source_database, source_table,
 maintain_node, checked_user_count, match_count, source_has_value_wide_null_count,
 value_mismatch_count, wide_has_value_source_null_count, user_not_in_wide_count,
 user_not_in_base_count, pending_count, match_rate, sample_error_user_nos,
 monitor_status, error_message)
WITH scope AS (
    SELECT user_no, MAX(batch_time) AS last_batch_time
    FROM dw_product.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 30 MINUTE)
    GROUP BY user_no
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time, s.last_batch_time
    FROM ods_product.jet_ucs_lps_user u
    INNER JOIN scope s ON u.user_no = s.user_no AND u.del_flag = 0
),
app_event_agg AS (
    SELECT t.user_no, MAX(t.event_time) AS app_open_time_latest
    FROM (
        SELECT e.user_no,
               CAST(FROM_UNIXTIME(TRY_CAST(TRIM(CAST(e.event_timestamp AS STRING)) AS BIGINT) / 1000) AS DATETIME) AS event_time
        FROM ods_product.jet_lps_lps_report_event e
        INNER JOIN base_users b ON e.user_no = b.user_no
        WHERE (e.report_event_name LIKE '%h5_app_launch%'
            OR e.report_event_name LIKE '%h5_app_foreground%'
            OR e.report_event_name LIKE '%A_app_launch%'
            OR e.report_event_name LIKE '%A_app_foreground%')
          AND e.created_time >= b.reg_time
          AND TRIM(CAST(e.event_timestamp AS STRING)) REGEXP '^[0-9]{13}$'
    ) t
    GROUP BY t.user_no
),
expected AS (
    SELECT b.user_no, b.last_batch_time, ae.app_open_time_latest
    FROM base_users b
    LEFT JOIN app_event_agg ae ON b.user_no = ae.user_no
),
unpivot AS (
    SELECT 'app_open_time_latest' AS field_name, 'ods_product' AS src_db, 'jet_lps_lps_report_event' AS src_tbl,
           e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.app_open_time_latest <=> w.app_open_time_latest THEN 'MATCH'
                WHEN e.app_open_time_latest IS NOT NULL AND w.app_open_time_latest IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.app_open_time_latest IS NULL AND w.app_open_time_latest IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END AS st
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
),
agg AS (
    SELECT field_name, MAX(src_db) AS src_db, MAX(src_tbl) AS src_tbl,
           COUNT(*) AS checked_user_count,
           SUM(CASE WHEN st = 'MATCH' THEN 1 ELSE 0 END) AS match_count,
           SUM(CASE WHEN st = 'SOURCE_HAS_VALUE_WIDE_NULL' THEN 1 ELSE 0 END) AS source_has_value_wide_null_count,
           SUM(CASE WHEN st = 'VALUE_MISMATCH' THEN 1 ELSE 0 END) AS value_mismatch_count,
           SUM(CASE WHEN st = 'WIDE_HAS_VALUE_SOURCE_NULL' THEN 1 ELSE 0 END) AS wide_has_value_source_null_count,
           SUM(CASE WHEN st = 'USER_NOT_IN_WIDE' THEN 1 ELSE 0 END) AS user_not_in_wide_count,
           SUM(CASE WHEN st = 'PENDING' THEN 1 ELSE 0 END) AS pending_count,
           SUBSTRING_INDEX(GROUP_CONCAT(CASE WHEN st IN ('SOURCE_HAS_VALUE_WIDE_NULL','VALUE_MISMATCH','WIDE_HAS_VALUE_SOURCE_NULL', 'USER_NOT_IN_WIDE') THEN user_no END, ','), ',', 10) AS sample_error_user_nos
    FROM unpivot GROUP BY field_name
)
SELECT
    CURDATE(), '${monitor_batch_id}', field_name, NOW(),
    src_db, src_tbl, '5分钟dwd+insert',
    checked_user_count, match_count, source_has_value_wide_null_count, value_mismatch_count,
    wide_has_value_source_null_count, user_not_in_wide_count, 0, pending_count,
    ROUND(match_count / NULLIF(checked_user_count - pending_count, 0), 6),
    sample_error_user_nos,
    CASE
        WHEN source_has_value_wide_null_count + value_mismatch_count
           + wide_has_value_source_null_count + user_not_in_wide_count = 0 THEN 'SUCCESS'
        WHEN (source_has_value_wide_null_count + value_mismatch_count
           + wide_has_value_source_null_count + user_not_in_wide_count) >= 50
          OR (source_has_value_wide_null_count + value_mismatch_count
           + wide_has_value_source_null_count + user_not_in_wide_count)
           / NULLIF(checked_user_count - pending_count, 0) >= 0.01 THEN 'FAILED'
        ELSE 'WARNING'
    END,
    NULL
FROM agg;

-- ---------------------------------------------------------------------
-- 节点K2：app_open_cnt_7d / app_open_cnt_15d（每日，rolling_tag 成功后执行）
-- 检查范围与 rolling_tag 的 affected_users 一致：宽表现有非0计数用户 ∪ 近16天有事件用户。
-- 不设 PENDING 分支：stg.batch_time 每 5 分钟被 prepare 刷成 NOW()，
--   任何基于 batch_time 新鲜度的挂起判定都会把所有活跃用户判成 PENDING（等于不比对）。
--   日更/5分钟两条链路都会写 app_open_cnt_*；业务允许最多1天的计算时点误差。
--   因此以最近1天内所有可能窗口的交集计数为下界、并集计数为上界，
--   宽表值落在闭区间内即视为 MATCH，而不是只比较当前/前一天两个离散时点。
-- ---------------------------------------------------------------------
INSERT INTO dw_product.dws_product_user_tag_wide_monitor
(monitor_date, batch_id, field_name, monitor_time, source_database, source_table,
 maintain_node, checked_user_count, match_count, source_has_value_wide_null_count,
 value_mismatch_count, wide_has_value_source_null_count, user_not_in_wide_count,
 user_not_in_base_count, pending_count, match_rate, sample_error_user_nos,
 monitor_status, error_message)
WITH current_nonzero_users AS (
    SELECT user_no
    FROM dw_product.dws_product_user_tag_wide
    WHERE COALESCE(app_open_cnt_7d, 0) > 0 OR COALESCE(app_open_cnt_15d, 0) > 0
),
recent_events AS (
    SELECT e.user_no,
           CAST(FROM_UNIXTIME(TRY_CAST(TRIM(CAST(e.event_timestamp AS STRING)) AS BIGINT) / 1000) AS DATETIME) AS event_time
    FROM ods_product.jet_lps_lps_report_event e
    INNER JOIN ods_product.jet_ucs_lps_user u ON e.user_no = u.user_no
    WHERE (e.report_event_name LIKE '%A_app_launch%' OR e.report_event_name LIKE '%A_app_foreground%')
      AND e.user_no IS NOT NULL
      AND TRIM(e.user_no) <> ''
      AND e.created_time >= DATE_SUB(NOW(), INTERVAL 16 DAY)
      AND TRIM(CAST(e.event_timestamp AS STRING)) REGEXP '^[0-9]{13}$'
      AND u.del_flag = 0
),
affected_users AS (
    SELECT user_no FROM current_nonzero_users
    UNION
    SELECT DISTINCT user_no FROM recent_events
),
changed_users AS (
    SELECT user_no, MAX(batch_time) AS last_batch_time
    FROM dw_product.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
    GROUP BY user_no
),
event_counts AS (
    SELECT user_no,
           SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 7 DAY)
                   AND event_time < DATE_SUB(NOW(), INTERVAL 1 DAY), 1, 0)) AS app_open_cnt_7d_min,
           SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 8 DAY), 1, 0)) AS app_open_cnt_7d_max,
           SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 15 DAY)
                   AND event_time < DATE_SUB(NOW(), INTERVAL 1 DAY), 1, 0)) AS app_open_cnt_15d_min,
           SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 16 DAY), 1, 0)) AS app_open_cnt_15d_max
    FROM recent_events GROUP BY user_no
),
expected AS (
    SELECT a.user_no,
           COALESCE(cu.last_batch_time, NULL) AS last_batch_time,
           COALESCE(c.app_open_cnt_7d_min, 0) AS app_open_cnt_7d_min,
           COALESCE(c.app_open_cnt_7d_max, 0) AS app_open_cnt_7d_max,
           COALESCE(c.app_open_cnt_15d_min, 0) AS app_open_cnt_15d_min,
           COALESCE(c.app_open_cnt_15d_max, 0) AS app_open_cnt_15d_max
    FROM affected_users a
    LEFT JOIN changed_users cu ON a.user_no = cu.user_no
    LEFT JOIN event_counts c ON a.user_no = c.user_no
),
unpivot AS (
    SELECT 'app_open_cnt_7d' AS field_name, 'ods_product' AS src_db, 'jet_lps_lps_report_event' AS src_tbl,
           e.user_no, e.last_batch_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.app_open_cnt_7d BETWEEN e.app_open_cnt_7d_min AND e.app_open_cnt_7d_max THEN 'MATCH'
                WHEN w.app_open_cnt_7d IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                ELSE 'VALUE_MISMATCH' END AS st
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'app_open_cnt_15d', 'ods_product', 'jet_lps_lps_report_event', e.user_no, e.last_batch_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.app_open_cnt_15d BETWEEN e.app_open_cnt_15d_min AND e.app_open_cnt_15d_max THEN 'MATCH'
                WHEN w.app_open_cnt_15d IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
),
agg AS (
    SELECT field_name, MAX(src_db) AS src_db, MAX(src_tbl) AS src_tbl,
           COUNT(*) AS checked_user_count,
           SUM(CASE WHEN st = 'MATCH' THEN 1 ELSE 0 END) AS match_count,
           SUM(CASE WHEN st = 'SOURCE_HAS_VALUE_WIDE_NULL' THEN 1 ELSE 0 END) AS source_has_value_wide_null_count,
           SUM(CASE WHEN st = 'VALUE_MISMATCH' THEN 1 ELSE 0 END) AS value_mismatch_count,
           SUM(CASE WHEN st = 'WIDE_HAS_VALUE_SOURCE_NULL' THEN 1 ELSE 0 END) AS wide_has_value_source_null_count,
           SUM(CASE WHEN st = 'USER_NOT_IN_WIDE' THEN 1 ELSE 0 END) AS user_not_in_wide_count,
           SUM(CASE WHEN st = 'PENDING' THEN 1 ELSE 0 END) AS pending_count,
           SUBSTRING_INDEX(GROUP_CONCAT(CASE WHEN st IN ('SOURCE_HAS_VALUE_WIDE_NULL','VALUE_MISMATCH','WIDE_HAS_VALUE_SOURCE_NULL', 'USER_NOT_IN_WIDE') THEN user_no END, ','), ',', 10) AS sample_error_user_nos
    FROM unpivot GROUP BY field_name
)
SELECT
    CURDATE(), '${monitor_daily_batch_id}', field_name, NOW(),
    src_db, src_tbl, '每日rolling_tag',
    checked_user_count, match_count, source_has_value_wide_null_count, value_mismatch_count,
    wide_has_value_source_null_count, user_not_in_wide_count, 0, pending_count,
    ROUND(match_count / NULLIF(checked_user_count - pending_count, 0), 6),
    sample_error_user_nos,
    CASE
        WHEN (source_has_value_wide_null_count + value_mismatch_count
           + wide_has_value_source_null_count + user_not_in_wide_count) = 0 THEN 'SUCCESS'
        WHEN (source_has_value_wide_null_count + value_mismatch_count
           + wide_has_value_source_null_count + user_not_in_wide_count)
           / NULLIF(checked_user_count - pending_count, 0) >= 0.01 THEN 'FAILED'
        ELSE 'WARNING'
    END,
    NULL
FROM agg;
