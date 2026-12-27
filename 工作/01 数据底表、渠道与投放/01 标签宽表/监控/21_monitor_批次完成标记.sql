-- =====================================================================
-- 监控批次完成标记。
-- 必须拆成两个海豚SQL节点：
--   1) monitor_finalize_5m：依赖全部5分钟监控模块成功；
--   2) monitor_finalize_daily：依赖两个每日监控模块成功。
-- Python 只读取带 __batch_complete__ 标记的批次，避免读取半批次数据。
-- =====================================================================

-- ---------------- 5分钟监控批次完成标记（预期69个字段 + 1个存在性检查） ----------------
INSERT INTO dw_product.dws_product_user_tag_wide_monitor
(monitor_date, batch_id, field_name, monitor_time, source_database, source_table,
 maintain_node, checked_user_count, match_count, source_has_value_wide_null_count,
 value_mismatch_count, wide_has_value_source_null_count, user_not_in_wide_count,
 user_not_in_base_count, pending_count, match_rate, sample_error_user_nos,
 monitor_status, error_message)
WITH stats AS (
    SELECT COUNT(DISTINCT field_name) AS actual_field_count
    FROM dw_product.dws_product_user_tag_wide_monitor
    WHERE batch_id = '${monitor_batch_id}'
      AND field_name <> '__batch_complete__'
)
SELECT
    CURDATE(),
    '${monitor_batch_id}',
    '__batch_complete__',
    NOW(),
    'dw_product',
    'dws_product_user_tag_wide_monitor',
    'monitor_finalize_5m',
    actual_field_count,
    CASE WHEN actual_field_count = 70 THEN actual_field_count ELSE 0 END,
    0, 0, 0, 0, 0, 0,
    CASE WHEN actual_field_count = 70 THEN 1 ELSE 0 END,
    NULL,
    CASE WHEN actual_field_count = 70 THEN 'SUCCESS' ELSE 'FAILED' END,
    CASE
        WHEN actual_field_count = 70 THEN NULL
        ELSE CONCAT('5分钟监控字段不完整：期望70，实际', CAST(actual_field_count AS STRING))
    END
FROM stats;

-- ---------------- 每日监控批次完成标记（预期9个字段） ----------------
INSERT INTO dw_product.dws_product_user_tag_wide_monitor
(monitor_date, batch_id, field_name, monitor_time, source_database, source_table,
 maintain_node, checked_user_count, match_count, source_has_value_wide_null_count,
 value_mismatch_count, wide_has_value_source_null_count, user_not_in_wide_count,
 user_not_in_base_count, pending_count, match_rate, sample_error_user_nos,
 monitor_status, error_message)
WITH stats AS (
    SELECT COUNT(DISTINCT field_name) AS actual_field_count
    FROM dw_product.dws_product_user_tag_wide_monitor
    WHERE batch_id = '${monitor_daily_batch_id}'
      AND field_name <> '__batch_complete__'
)
SELECT
    CURDATE(),
    '${monitor_daily_batch_id}',
    '__batch_complete__',
    NOW(),
    'dw_product',
    'dws_product_user_tag_wide_monitor',
    'monitor_finalize_daily',
    actual_field_count,
    CASE WHEN actual_field_count = 9 THEN actual_field_count ELSE 0 END,
    0, 0, 0, 0, 0, 0,
    CASE WHEN actual_field_count = 9 THEN 1 ELSE 0 END,
    NULL,
    CASE WHEN actual_field_count = 9 THEN 'SUCCESS' ELSE 'FAILED' END,
    CASE
        WHEN actual_field_count = 9 THEN NULL
        ELSE CONCAT('每日监控字段不完整：期望9，实际', CAST(actual_field_count AS STRING))
    END
FROM stats;
