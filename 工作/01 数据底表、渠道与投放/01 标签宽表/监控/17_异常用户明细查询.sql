-- =====================================================================
-- 异常用户明细查询（排查用，只读）
-- 用法：选择对应模块SQL，将 agg 之前的部分改为返回明细，
--       或直接使用下列通用模板。sample_error_user_nos 可先定位可疑用户。
-- =====================================================================

-- 1) 查看某批次全部异常字段概览
SELECT monitor_date, batch_id, field_name, source_table, maintain_node,
       checked_user_count, match_count,
       source_has_value_wide_null_count, value_mismatch_count,
       wide_has_value_source_null_count, user_not_in_wide_count,
       pending_count, match_rate, monitor_status, sample_error_user_nos
FROM dw_product.dws_product_user_tag_wide_monitor
WHERE batch_id = '20260916_1335_5m'
  AND (source_has_value_wide_null_count + value_mismatch_count
     + wide_has_value_source_null_count + user_not_in_wide_count) > 0
ORDER BY value_mismatch_count DESC;

-- 2) 某字段异常用户明细（以 marital_status 为例，复现模块A口径）
WITH scope AS (
    SELECT user_no, MAX(batch_time) AS last_batch_time
    FROM dw_product.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 30 MINUTE)
    GROUP BY user_no
),
ext_ranked AS (
    SELECT e.user_no, e.marital_status,
           ROW_NUMBER() OVER (PARTITION BY e.user_no
               ORDER BY COALESCE(e.updated_time, e.created_time) DESC) AS rn
    FROM ods_product.jet_ucs_lps_user_ext e
    INNER JOIN scope s ON e.user_no = s.user_no
    WHERE e.del_flag = 0
)
SELECT e.user_no, e.marital_status AS expected_value, w.marital_status AS wide_value,
       w.etl_update_time, e.last_batch_time,
       CASE
           WHEN e.marital_status <=> w.marital_status THEN 'MATCH'
           WHEN e.marital_status IS NOT NULL AND w.marital_status IS NULL THEN 'SOURCE_HAS_VALUE_WIDE_NULL'
           WHEN e.marital_status IS NULL AND w.marital_status IS NOT NULL THEN 'WIDE_HAS_VALUE_SOURCE_NULL'
           ELSE 'VALUE_MISMATCH' END AS check_status
FROM ods_product.jet_ucs_lps_user u
INNER JOIN scope s ON u.user_no = s.user_no
LEFT JOIN (SELECT * FROM ext_ranked WHERE rn = 1) e ON u.user_no = e.user_no
LEFT JOIN dw_product.dws_product_user_tag_wide w ON u.user_no = w.user_no
WHERE NOT (e.marital_status <=> w.marital_status)
LIMIT 200;

-- 3) 拉取历史异常用户清单（近7天多次出现的用户，优先排查）
SELECT sample_error_user_nos, field_name, COUNT(*) AS error_batch_cnt,
       MAX(monitor_time) AS last_error_time
FROM dw_product.dws_product_user_tag_wide_monitor
WHERE monitor_date >= DATE_SUB(CURDATE(), INTERVAL 7 DAY)
  AND (source_has_value_wide_null_count + value_mismatch_count
     + wide_has_value_source_null_count) > 0
GROUP BY sample_error_user_nos, field_name
ORDER BY error_batch_cnt DESC;
