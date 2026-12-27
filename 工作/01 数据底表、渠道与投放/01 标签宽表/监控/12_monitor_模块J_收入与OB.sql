-- =====================================================================
-- 模块J：收入认证 + OB（5分钟监控）
-- 挂起判定：w.etl_update_time < e.last_batch_time（与模块A~I一致；
--   不可用 batch_time 时间新鲜度，因 prepare 每轮把 24h 内变更用户重写为 NOW()）
-- 覆盖字段：is_need, is_start, is_submit, is_pass, ob_start, ob_submit, ob_pass, outbound_call_state
-- 口径依据：5分钟dwd.sql(12/13/14表) + 5分钟insert.sql
-- =====================================================================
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
lr_flow_users AS (
    SELECT DISTINCT p.user_no
    FROM dw_product.dwd_lps_flow_pre p
    INNER JOIN base_users b ON p.user_no = b.user_no
    WHERE p.flow_type = 'LR' AND p.start_draw_time IS NOT NULL
),
income_verify_agg AS (
    SELECT v.user_no,
           CASE
               WHEN MAX(CASE WHEN v.need_income = 'Y' THEN 1 ELSE 0 END) = 1 THEN 'Y'
               WHEN MAX(CASE WHEN v.need_income = 'N' THEN 1 ELSE 0 END) = 1 THEN 'N'
               ELSE NULL END AS need_income
    FROM ods_product.jet_lps_lps_flow_income_verify v
    INNER JOIN base_users b ON v.user_no = b.user_no AND v.created_time >= b.reg_time
    GROUP BY v.user_no
),
income_latest_time AS (
    SELECT i.user_no, MAX(COALESCE(i.updated_time, i.created_time)) AS latest_time
    FROM ods_product.jet_lps_lps_user_income i
    INNER JOIN base_users b ON i.user_no = b.user_no AND i.created_time >= b.reg_time
    GROUP BY i.user_no
),
income_latest_id AS (
    SELECT i.user_no, MAX(i.id) AS latest_id
    FROM ods_product.jet_lps_lps_user_income i
    INNER JOIN income_latest_time t
        ON i.user_no = t.user_no
       AND COALESCE(i.updated_time, i.created_time) = t.latest_time
    GROUP BY i.user_no
),
income_one AS (
    SELECT i.user_no, i.auth_result
    FROM ods_product.jet_lps_lps_user_income i
    INNER JOIN income_latest_id x ON i.user_no = x.user_no AND i.id = x.latest_id
),
ob_latest_time AS (
    SELECT o.user_no, MAX(COALESCE(o.updated_time, o.created_time)) AS latest_time
    FROM ods_product.jet_lps_lps_ob_main o
    INNER JOIN base_users b ON o.user_no = b.user_no AND o.created_time >= b.reg_time
    WHERE o.del_flag = 0
    GROUP BY o.user_no
),
ob_latest_id AS (
    SELECT o.user_no, MAX(o.id) AS latest_id
    FROM ods_product.jet_lps_lps_ob_main o
    INNER JOIN ob_latest_time t
        ON o.user_no = t.user_no
       AND COALESCE(o.updated_time, o.created_time) = t.latest_time
    WHERE o.del_flag = 0
    GROUP BY o.user_no
),
ob_one AS (
    SELECT o.user_no, o.flow_status, o.flow_result
    FROM ods_product.jet_lps_lps_ob_main o
    INNER JOIN ob_latest_id x ON o.user_no = x.user_no AND o.id = x.latest_id
    WHERE o.del_flag = 0
),
-- ===== outbound_call_state（源：ods_ops.jet_crm_outbound_call_record，口径复刻 5分钟dwd.sql 第14节）=====
-- 外呼口径只看有效用户：user 表 del_flag=0（与 dwd 第14节一致；外呼记录表本身无 del_flag 列）
outbound_base AS (
    SELECT b.user_no
    FROM base_users b
    INNER JOIN ods_product.jet_ucs_lps_user u
        ON b.user_no = u.user_no AND u.del_flag = 0
),
-- 有外呼记录的有效用户
outbound_users AS (
    SELECT o.user_no
    FROM ods_ops.jet_crm_outbound_call_record o
    INNER JOIN outbound_base b ON o.user_no = b.user_no
    GROUP BY o.user_no
),
-- 最新回调三级降序：callback_time -> COALESCE(updated_time,created_time) -> id
latest_callback_time AS (
    SELECT o.user_no, MAX(o.callback_time) AS latest_callback_time
    FROM ods_ops.jet_crm_outbound_call_record o
    INNER JOIN outbound_base b ON o.user_no = b.user_no
    WHERE o.callback_time IS NOT NULL
    GROUP BY o.user_no
),
latest_callback_sort_time AS (
    SELECT o.user_no, t.latest_callback_time,
           MAX(COALESCE(o.updated_time, o.created_time)) AS latest_sort_time
    FROM ods_ops.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_time t
        ON o.user_no = t.user_no AND o.callback_time = t.latest_callback_time
    GROUP BY o.user_no, t.latest_callback_time
),
latest_callback_id AS (
    SELECT o.user_no, MAX(o.id) AS latest_id
    FROM ods_ops.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_sort_time t
        ON o.user_no = t.user_no AND o.callback_time = t.latest_callback_time
       AND COALESCE(o.updated_time, o.created_time) = t.latest_sort_time
    GROUP BY o.user_no
),
-- 最终取到的最新回调行（记录表无 del_flag；三级降序后唯一一条）
latest_callback AS (
    SELECT o.user_no, o.callback_time, CAST(o.call_state AS INT) AS call_state
    FROM ods_ops.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_id i
        ON o.user_no = i.user_no AND o.id = i.latest_id
),
expected AS (
    SELECT b.user_no, b.last_batch_time,
           CASE
               WHEN lrf.user_no IS NOT NULL AND iv.need_income = 'Y' THEN 'Y'
               WHEN lrf.user_no IS NOT NULL AND iv.need_income = 'N' THEN 'N'
               WHEN lrf.user_no IS NOT NULL AND iv.user_no IS NULL THEN 'N'
               ELSE NULL END AS is_need,
           CASE WHEN ii.user_no IS NOT NULL THEN 'Y' ELSE 'N' END AS is_start,
           CASE
               WHEN ii.user_no IS NULL THEN NULL
               WHEN ii.auth_result IN ('OK', 'KO') THEN 'Y'
               ELSE 'N' END AS is_submit,
           CASE
               WHEN ii.user_no IS NULL OR ii.auth_result IS NULL THEN NULL
               WHEN ii.auth_result = 'OK' THEN 'Y'
               ELSE 'N' END AS is_pass,
           CASE WHEN ob.user_no IS NOT NULL THEN 'Y' ELSE 'N' END AS ob_start,
           CASE
               WHEN ob.user_no IS NULL THEN NULL
               WHEN ob.flow_status = 'COMPLETED' THEN 'Y'
               ELSE 'N' END AS ob_submit,
           CASE
               WHEN ob.user_no IS NULL THEN NULL
               WHEN ob.flow_result = 'SUCCESS' THEN 'Y'
               ELSE 'N' END AS ob_pass,
           CASE WHEN ou.user_no IS NULL THEN 999
                WHEN lcb.callback_time IS NULL THEN 888
                ELSE lcb.call_state END AS outbound_call_state
    FROM base_users b
    LEFT JOIN lr_flow_users lrf ON b.user_no = lrf.user_no
    LEFT JOIN income_verify_agg iv ON b.user_no = iv.user_no
    LEFT JOIN income_one ii ON b.user_no = ii.user_no
    LEFT JOIN ob_one ob ON b.user_no = ob.user_no
    LEFT JOIN outbound_users ou ON b.user_no = ou.user_no
    LEFT JOIN latest_callback lcb ON b.user_no = lcb.user_no
),
unpivot AS (
    SELECT 'is_need' AS field_name, 'dw_product,ods_product' AS src_db, 'dwd_lps_flow_pre,jet_lps_lps_flow_income_verify' AS src_tbl,
           e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.is_need <=> w.is_need THEN 'MATCH'
                WHEN e.is_need IS NOT NULL AND w.is_need IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.is_need IS NULL AND w.is_need IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END AS st
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'is_start', 'ods_product', 'jet_lps_lps_user_income', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.is_start <=> w.is_start THEN 'MATCH'
                WHEN e.is_start IS NOT NULL AND w.is_start IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.is_start IS NULL AND w.is_start IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'is_submit', 'ods_product', 'jet_lps_lps_user_income', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.is_submit <=> w.is_submit THEN 'MATCH'
                WHEN e.is_submit IS NOT NULL AND w.is_submit IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.is_submit IS NULL AND w.is_submit IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'is_pass', 'ods_product', 'jet_lps_lps_user_income', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.is_pass <=> w.is_pass THEN 'MATCH'
                WHEN e.is_pass IS NOT NULL AND w.is_pass IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.is_pass IS NULL AND w.is_pass IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'ob_start', 'ods_product', 'jet_lps_lps_ob_main', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.ob_start <=> w.ob_start THEN 'MATCH'
                WHEN e.ob_start IS NOT NULL AND w.ob_start IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.ob_start IS NULL AND w.ob_start IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'ob_submit', 'ods_product', 'jet_lps_lps_ob_main', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.ob_submit <=> w.ob_submit THEN 'MATCH'
                WHEN e.ob_submit IS NOT NULL AND w.ob_submit IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.ob_submit IS NULL AND w.ob_submit IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'ob_pass', 'ods_product', 'jet_lps_lps_ob_main', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.ob_pass <=> w.ob_pass THEN 'MATCH'
                WHEN e.ob_pass IS NOT NULL AND w.ob_pass IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.ob_pass IS NULL AND w.ob_pass IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
                ELSE 'VALUE_MISMATCH' END
    FROM expected e LEFT JOIN dw_product.dws_product_user_tag_wide w ON e.user_no = w.user_no
    UNION ALL
    SELECT 'outbound_call_state', 'ods_ops', 'jet_crm_outbound_call_record', e.user_no, e.last_batch_time, w.etl_update_time,
           CASE WHEN w.user_no IS NULL THEN 'USER_NOT_IN_WIDE'
                WHEN w.etl_update_time < e.last_batch_time THEN 'PENDING'
                WHEN e.outbound_call_state <=> w.outbound_call_state THEN 'MATCH'
                WHEN e.outbound_call_state IS NOT NULL AND w.outbound_call_state IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
                WHEN e.outbound_call_state IS NULL AND w.outbound_call_state IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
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
