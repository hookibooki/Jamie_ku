-- =====================================================================
-- 指定 user_no 单用户排查SQL
-- 用法：将 :USER_NO_LIST 替换为逗号分隔的 user_no 列表，例如：
--   ('user_no_001','user_no_002')
-- 返回：该用户在宽表的全部关键字段值 + 主要来源表最新值，人工比对。
-- =====================================================================

-- 1) 宽表现状
SELECT *
FROM dw_product.dws_product_user_tag_wide
WHERE user_no IN :USER_NO_LIST;

-- 2) 变更名单与批次时间（是否进入5分钟批次 / 是否PENDING期）
SELECT user_no, MAX(batch_time) AS last_batch_time
FROM dw_product.stg_product_user_tag_changed_user
WHERE user_no IN :USER_NO_LIST
GROUP BY user_no;

-- 3) 主表与扩展表
SELECT u.user_no, u.del_flag, u.created_time AS reg_time, u.birth_date, u.gender, u.red_flag,
       e.marital_status, e.occupation, e.job_position,
       e.net_monthly_income, e.gross_annual_income,
       COALESCE(e.updated_time, e.created_time) AS ext_latest_time
FROM ods_product.jet_ucs_lps_user u
LEFT JOIN ods_product.jet_ucs_lps_user_ext e ON u.user_no = e.user_no AND e.del_flag = 0
WHERE u.user_no IN :USER_NO_LIST;

-- 4) 授信（三套排序的最新行各取一条，与宽表口径对照）
WITH reg AS (
    SELECT user_no, created_time AS reg_time
    FROM ods_product.jet_ucs_lps_user WHERE user_no IN :USER_NO_LIST
)
SELECT c.user_no, c.credit_status, c.credit_line, c.credit_confirm_amount,
       c.credit_comfirm_time, c.appr_finished_time, c.created_time,
       COALESCE(c.updated_time, c.created_time) AS sort_time
FROM ods_product.jet_lps_lps_flow_credit c
INNER JOIN reg ON c.user_no = reg.user_no AND c.created_time >= reg.reg_time
ORDER BY c.user_no, c.created_time DESC;

-- 5) 动支与签约
WITH reg AS (
    SELECT user_no, created_time AS reg_time
    FROM ods_product.jet_ucs_lps_user WHERE user_no IN :USER_NO_LIST
)
SELECT d.user_no, d.created_time, d.contact_sign_time, d.appr_finished_time,
       d.credit_status, d.loan_amount, d.del_flag
FROM ods_product.jet_lps_lps_flow_drawdown d
INNER JOIN reg ON d.user_no = reg.user_no AND d.created_time >= reg.reg_time
ORDER BY d.user_no, d.created_time DESC;

-- 6) 风险评分（最新一条，与宽表口径对照）
WITH reg AS (
    SELECT user_no, created_time AS reg_time
    FROM ods_product.jet_ucs_lps_user WHERE user_no IN :USER_NO_LIST
)
SELECT r.userno, r.date_appl1, r.custGroup_new, r.risk_score, r.scoreBackup
FROM dw_risk.riskpolicy_onboarding_base_yhl r
INNER JOIN reg ON r.userno = reg.user_no AND r.date_appl1 >= reg.reg_time
ORDER BY r.userno, r.date_appl1 DESC;

-- 7) KYC / IBAN / OB / 收入认证 最新状态
WITH reg AS (
    SELECT user_no, created_time AS reg_time
    FROM ods_product.jet_ucs_lps_user WHERE user_no IN :USER_NO_LIST
)
SELECT 'KYC' AS src, k.user_no, k.created_time, k.kyc_status, k.kyc_result, k.confirmed,
       k.cert_auth_result, k.face_comparison_result, k.del_flag
FROM ods_product.jet_lps_lps_user_kyc k
INNER JOIN reg ON k.user_no = reg.user_no
WHERE k.scenario = 'combine' AND k.del_flag = 0
UNION ALL
SELECT 'IBAN', i.user_no, i.created_time, i.status, NULL, NULL, NULL, NULL, NULL
FROM ods_product.jet_lps_lps_user_iban i
INNER JOIN reg ON i.user_no = reg.user_no AND i.created_time >= reg.reg_time
UNION ALL
SELECT 'OB', o.user_no, o.created_time, o.flow_status, o.flow_result, NULL, NULL, NULL, NULL
FROM ods_product.jet_lps_lps_ob_main o
INNER JOIN reg ON o.user_no = reg.user_no AND o.created_time >= reg.reg_time
WHERE o.del_flag = 0
UNION ALL
SELECT 'INCOME', ii.user_no, ii.created_time, ii.auth_result, NULL, NULL, NULL, NULL, NULL
FROM ods_product.jet_lps_lps_user_income ii
INNER JOIN reg ON ii.user_no = reg.user_no AND ii.created_time >= reg.reg_time
ORDER BY 1, 2, 3 DESC;

-- 8) 该用户历史监控结果
SELECT monitor_time, batch_id, field_name, match_rate, monitor_status, sample_error_user_nos
FROM dw_product.dws_product_user_tag_wide_monitor
WHERE monitor_date >= DATE_SUB(CURDATE(), INTERVAL 7 DAY)
  AND sample_error_user_nos LIKE CONCAT('%', :ONE_USER_NO, '%')
ORDER BY monitor_time DESC;
