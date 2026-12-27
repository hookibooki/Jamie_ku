-- =====================================================================
-- 模块N：用户存在性检查（USER_NOT_IN_WIDE / USER_NOT_IN_BASE）
-- 节点1（5分钟）：scope 为近24小时变更名单
-- 节点2（每日，age_tag/rolling_tag 后）：同 scope，批次后缀 _daily
-- field_name 固定为 __user_existence__
-- =====================================================================

-- ---------------- 节点1：每日跟随5分钟工作流执行一次 ----------------
INSERT INTO dw_product.dws_product_user_tag_wide_monitor
(monitor_date, batch_id, field_name, monitor_time, source_database, source_table,
 maintain_node, checked_user_count, match_count, source_has_value_wide_null_count,
 value_mismatch_count, wide_has_value_source_null_count, user_not_in_wide_count,
 user_not_in_base_count, pending_count, match_rate, sample_error_user_nos,
 monitor_status, error_message)
WITH changed_users AS (
    SELECT user_no, MAX(batch_time) AS last_batch_time
    FROM dw_product.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
    GROUP BY user_no
),
valid_master AS (
    SELECT user_no FROM ods_product.jet_ucs_lps_user WHERE del_flag = 0
),
valid_changed_users AS (
    SELECT c.user_no
    FROM changed_users c
    INNER JOIN valid_master m ON c.user_no = m.user_no
),
not_in_wide AS (
    SELECT c.user_no
    FROM valid_changed_users c
    LEFT JOIN dw_product.dws_product_user_tag_wide w ON c.user_no = w.user_no
    WHERE w.user_no IS NULL
),
-- prepare 的17个业务来源表中近24小时出现，但用户主表缺失或 del_flag != 0 的用户
not_in_base AS (
    SELECT DISTINCT x.user_no
    FROM (
        SELECT e.user_no FROM ods_product.jet_ucs_lps_user_ext e
          WHERE COALESCE(e.updated_time, e.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT i.user_no FROM dw_product.dwd_lps_user_income i
          WHERE COALESCE(i.updated_time, i.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT a.user_no FROM dw_market.dm_user_register_attribution a
          WHERE COALESCE(a.updated_time, a.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT a.user_no FROM ods_market.jet_mos_mos_user_complete_attribution a
          WHERE COALESCE(a.updated_time, a.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT p.user_no FROM dw_product.dwd_lps_flow_pre p
          WHERE COALESCE(p.updated_time, p.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT l.user_no FROM ods_product.jet_ucs_lps_login_log l
          WHERE COALESCE(l.updated_time, l.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT a.user_no FROM ods_product.jet_ucs_ucs_user_agent_info a
          WHERE COALESCE(a.updated_time, a.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT c.user_no FROM ods_product.jet_lps_lps_flow_credit c
          WHERE COALESCE(c.updated_time, c.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT m.user_no FROM ods_product.jet_lps_lps_marketing_auth_log m
          WHERE COALESCE(m.updated_time, m.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT o.user_no FROM ods_product.jet_lps_lps_onfido_callback o
          WHERE o.created_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT k.user_no FROM ods_product.jet_lps_lps_user_kyc k
          WHERE COALESCE(k.updated_time, k.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT i.user_no FROM ods_product.jet_lps_lps_user_iban i
          WHERE COALESCE(i.updated_time, i.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT l.user_no FROM ods_loancore.jet_ams_cl_credit_limit l
          WHERE COALESCE(l.updated_time, l.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT d.user_no FROM ods_product.jet_lps_lps_flow_drawdown d
          WHERE COALESCE(d.updated_time, d.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT r.userno AS user_no FROM dw_risk.riskpolicy_onboarding_base_yhl r
          WHERE r.date_appl1 >= DATE_SUB(CURDATE(), INTERVAL 1 DAY)
        UNION ALL
        SELECT n.user_no FROM ods_loancore.jet_lcs_ln_loan_note n
          WHERE COALESCE(n.updated_time, n.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT v.user_no FROM ods_product.jet_lps_lps_flow_income_verify v
          WHERE COALESCE(v.updated_time, v.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT i.user_no FROM ods_product.jet_lps_lps_user_income i
          WHERE COALESCE(i.updated_time, i.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT o.user_no FROM ods_product.jet_lps_lps_ob_main o
          WHERE COALESCE(o.updated_time, o.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT e.user_no FROM ods_product.jet_lps_lps_report_event e
          WHERE e.created_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
        UNION ALL
        SELECT o.user_no FROM ods_ops.jet_crm_outbound_call_record o
          WHERE COALESCE(o.updated_time, o.created_time) >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
    ) x
    WHERE NOT EXISTS (
        SELECT 1 FROM ods_product.jet_ucs_lps_user u
        WHERE u.user_no = x.user_no AND u.del_flag = 0
    )
),
cnt AS (
    SELECT
        (SELECT COUNT(*) FROM valid_changed_users) AS checked_user_count,
        (SELECT COUNT(*) FROM not_in_wide) AS user_not_in_wide_count,
        (SELECT COUNT(*) FROM not_in_base) AS user_not_in_base_count
)
SELECT
    CURDATE(),
    '${monitor_batch_id}',
    '__user_existence__',
    NOW(),
    'dw_product',
    'jet_ucs_lps_user + prepare全部来源表',
    'prepare/dwd/insert',
    checked_user_count,
    checked_user_count - user_not_in_wide_count AS match_count,
    0, 0, 0,
    user_not_in_wide_count,
    user_not_in_base_count,
    0,
    ROUND((checked_user_count - user_not_in_wide_count) / NULLIF(checked_user_count, 0), 6),
    (SELECT SUBSTRING_INDEX(GROUP_CONCAT(user_no, ','), ',', 20) FROM not_in_wide) AS sample_error_user_nos,
    CASE
        WHEN user_not_in_wide_count > 0 THEN 'FAILED'
        WHEN user_not_in_base_count > 100 THEN 'WARNING'
        ELSE 'SUCCESS'
    END,
    NULL
FROM cnt
GROUP BY checked_user_count, user_not_in_wide_count, user_not_in_base_count;
