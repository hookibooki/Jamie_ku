-- OB补件：会话时区须为Europe/Rome；旧OB行为字段保持原口径。
-- Stg2 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 前置依赖：先完成同目录5分钟dwd.sql节点，
-- 再执行本文件；本文件不再直接计算 ROW_NUMBER。
INSERT INTO dw_product_stg2.dws_product_user_tag_wide
(
    `user_no`,
    `age`,
    `gender`,
    `marital_status`,
    `occupation`,
    `job_position`,
    `monthly_income`,
    `reg_utm_source`,
    `reg_client_type`,
    `comp_utm_source`,
    `comp_client_type`,
    `referrer_group`,
    `phone_type`,
    `reg_time`,
    `kyc_start_time`,
    `comp_time`,
    `reg_to_comp_minutes`,
    `reg_to_comp_day`,
    `reg_to_kyc_minutes`,
    `kyc_to_comp_minutes`,
    `credit_to_loan_minutes`,
    `reg_to_now_days`,
    `kyc_to_now_days`,
    `is_auth_agree`,
    `personal_time_status`,
    `work_time_status`,
    `family_time_status`,
    `is_cert_start`,
    `is_cert_comp`,
    `cert_auth_result`,
    `is_face_start`,
    `face_comparison_result`,
    `is_kyc_completed`,
    `is_kyc_success`,
    `is_kyc_confirmed`,
    `is_iban_no_start`,
    `is_iban_no_pass`,
    `is_iban_comp`,
    `red_flag`,
    `credit_status`,
    `apply_amount`,
    `credit_line`,
    `credit_confirm_amount`,
    `available_amount`,
    `frozen_amount`,
    `credit_utilization_rate`,
    `credit_apply_cmp`,
    `confirm_apply_cmp`,
    `custGroup_new_JC`,
    `risk_score_CM`,
    `scoreBackup_JC`,
    `credit_pass_time`,
    `credit_reject_time`,
    `credit_pass_days`,
    `credit_to_loanstart_minutes`,
    `credit_to_loanstart_day`,
    `confirm_to_loan_start_minutes`,
    `confirm_to_loan_start_day`,
    `credit_to_sign_day`,
    `credit_to_loanrisk_minutes`,
    `current_loan_status`,
    `is_ban_restrict`,
    `first_sign_amount`,
    `loan_sign_num`,
    `app_open_time_latest`,
    `loan_start_time`,
    `loan_risk_time`,
    `loan_risk_appr_time`,
    `loan_risk_appr_result`,
    `loan_sign_time`,
    `is_need`,
    `is_start`,
    `is_submit`,
    `is_pass`,
    `ob_start`,
    `ob_submit`,
    `ob_pass`,
    `app_open_cnt_7d`,
    `app_open_cnt_15d`,
    `outbound_call_state`,
    `etl_update_time`,
    `score_credit_apply_all_Level_v1`,
    `score_credit_apply_all_Score_v1`,
    `ob_supplement_status`,
    `ob_supplement_day`
)
WITH
-- 变更用户已由前置节点“5分钟prepare”物化，避免该集合在多个CTE中被重复计算。
changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT
        u.user_no,
        u.birth_date,
        u.gender,
        u.red_flag,
        u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c
        ON u.user_no = c.user_no
    WHERE u.del_flag = 0
),

ob_supplement_one AS (
    SELECT d.user_no, d.apply_req_no, d.credit_status, d.supplement_status,
           d.start_time, d.expire_time
    FROM dw_product_stg2.dwd_product_user_tag_ob_supplement d
    INNER JOIN base_users b ON d.user_no = b.user_no
),

market_level_one AS (
    SELECT d.user_no,d.score_credit_apply_all_Level_v1,d.score_credit_apply_all_Score_v1
    FROM dw_product_stg2.dwd_product_user_tag_market_level d
    INNER JOIN base_users b ON d.user_no=b.user_no
),

user_ext_one AS (
    SELECT e.user_no, e.marital_status, e.occupation, e.job_position, e.net_monthly_income, e.gross_annual_income
    FROM dw_product_stg2.dwd_product_user_tag_user_ext e
    INNER JOIN base_users b
        ON e.user_no = b.user_no
),

reg_attr_one AS (
    SELECT a.user_no, a.utm_source_new, a.client_type_detail
    FROM dw_product_stg2.dwd_product_user_tag_reg_attr a
    INNER JOIN base_users b
        ON a.user_no = b.user_no
),

-- 完件归因及完件客户载体仅取完件归因表，不使用注册归因兜底。
comp_attr_one AS (
    SELECT a.user_no, a.comp_utm_source, a.comp_client_type
    FROM dw_product_stg2.dwd_product_user_tag_comp_attr a
    INNER JOIN base_users b
        ON a.user_no = b.user_no
),

flow_pre_one AS (
    SELECT
        p.user_no,
        p.apply_amount,
        p.personal_time,
        p.work_time,
        p.family_time,
        p.iban_time,
        p.client_type_detail,
        p.loan_start_time,
        p.has_lr_flow,
        p.has_iban_time
    FROM dw_product_stg2.dwd_product_user_tag_flow_pre p
    INNER JOIN base_users b
        ON p.user_no = b.user_no
),

referrer_group_one AS (
    SELECT l.user_no, l.referrer_group
    FROM dw_product_stg2.dwd_product_user_tag_login l
    INNER JOIN base_users b
        ON l.user_no = b.user_no
),

phone_one AS (
    SELECT p.user_no, p.device_brand
    FROM dw_product_stg2.dwd_product_user_tag_agent p
    INNER JOIN base_users b
        ON p.user_no = b.user_no
),

credit_one AS (
    SELECT
        c.user_no,
        c.apply_req_no,
        c.comp_time,
        c.credit_status,
        c.appr_finished_time,
        c.credit_pass_time,
        c.credit_reject_time,
        c.credit_line,
        c.credit_confirm_amount,
        c.credit_confirm_time
    FROM dw_product_stg2.dwd_product_user_tag_flow_credit c
    INNER JOIN base_users b
        ON c.user_no = b.user_no
),

marketing_auth_one AS (
    SELECT
        m.user_no,
        CASE
            WHEN MAX(CASE WHEN LOWER(m.auth_item) IN ('sdp', 'sdpedg') THEN 1 ELSE 0 END) = 1
            THEN 'Y' ELSE 'N'
        END AS is_auth_agree
    FROM ods_product_stg2.jet_lps_lps_marketing_auth_log m
    INNER JOIN base_users b
        ON m.user_no = b.user_no
       AND m.created_time >= b.reg_time
    WHERE m.is_valid = 'Y'
      AND m.del_flag = 0
    GROUP BY m.user_no
),

onfido_one AS (
    SELECT
        d.user_no,
        d.is_cert_start,
        d.is_cert_comp,
        d.is_face_start
    FROM dw_product_stg2.dwd_product_user_tag_onfido d
    INNER JOIN base_users b
        ON d.user_no = b.user_no
),

-- 排序已在前置DWD物化，主INSERT不新增窗口函数。
kyc_results_latest AS (
    SELECT d.user_no, d.cert_auth_result, d.face_comparison_result
    FROM dw_product_stg2.dwd_product_user_tag_kyc_latest d
    INNER JOIN base_users b ON d.user_no = b.user_no
),

user_kyc_agg AS (
    SELECT
        k.user_no,
        MIN(k.created_time) AS kyc_start_time,
        MAX(CASE WHEN kyc_status = 'COMPLETED' THEN 'Y' ELSE 'N' END) AS is_kyc_completed,
        MAX(CASE WHEN kyc_status = 'COMPLETED' AND kyc_result = 'SUCCESS' THEN 'Y' ELSE 'N' END) AS is_kyc_success,
        MAX(CASE WHEN kyc_status = 'COMPLETED' AND kyc_result = 'SUCCESS' AND confirmed = 'Y' THEN 'Y' ELSE 'N' END) AS is_kyc_confirmed
    FROM ods_product_stg2.jet_lps_lps_user_kyc k
    INNER JOIN base_users b
        ON k.user_no = b.user_no
    WHERE k.scenario = 'combine'
      AND k.del_flag = 0
    GROUP BY k.user_no
),

user_kyc_one AS (
    SELECT a.user_no, a.kyc_start_time,
           r.cert_auth_result, r.face_comparison_result,
           a.is_kyc_completed, a.is_kyc_success, a.is_kyc_confirmed
    FROM user_kyc_agg a
    LEFT JOIN kyc_results_latest r ON a.user_no = r.user_no
),

iban_start_condition AS (
    SELECT k.user_no
    FROM ods_product_stg2.jet_lps_lps_user_kyc k
    INNER JOIN base_users b
        ON k.user_no = b.user_no
    WHERE k.del_flag = 0
      AND k.confirmed = 'Y'
    GROUP BY k.user_no
),

iban_one AS (
    SELECT
        i.user_no,
        'Y' AS is_iban_no_start,
        CASE
            WHEN i.status = 'PASS' THEN 'Y'
            WHEN i.status = 'AUTH_FAIL' THEN 'N'
            ELSE NULL
        END AS is_iban_no_pass
    FROM dw_product_stg2.dwd_product_user_tag_user_iban i
    INNER JOIN base_users b
        ON i.user_no = b.user_no
),

credit_limit_one AS (
    SELECT l.user_no, l.available_amount, l.frozen_amount
    FROM dw_product_stg2.dwd_product_user_tag_credit_limit l
    INNER JOIN base_users b
        ON l.user_no = b.user_no
),

draw_one AS (
    SELECT
        d.user_no,
        d.draw_record_count,
        d.signed_draw_count,
        d.signed_loan_amount,
        d.loan_risk_time,
        d.loan_sign_time,
        d.appr_finished_time,
        d.credit_status,
        d.first_sign_amount
    FROM dw_product_stg2.dwd_product_user_tag_flow_drawdown d
    INNER JOIN base_users b
        ON d.user_no = b.user_no
),

risk_one AS (
    SELECT r.userno, r.custGroup_new, r.risk_score, r.scoreBackup
    FROM dw_product_stg2.dwd_product_user_tag_risk r
    INNER JOIN base_users b
        ON r.userno = b.user_no
),

active_ban_users AS (
    SELECT DISTINCT br.ban_no AS user_no
    FROM ods_product_stg2.jet_lps_lps_ban_record br
    INNER JOIN base_users b
        ON br.ban_no = b.user_no
    WHERE br.expire_time > NOW()

    UNION

    -- 禁申或有效管制任一命中：is_ban_restrict=Y，current_loan_status=NULL；UNION去重。
    SELECT ur.user_no
    FROM ods_product_stg2.jet_ucs_ucs_user_restriction ur
    INNER JOIN base_users b
        ON ur.user_no = b.user_no
    WHERE ur.status = 'ACTIVE'
      AND ur.del_flag = 0
),

loan_status_one AS (
    SELECT
        n.user_no,
        COUNT(*) AS loan_note_count,
        SUM(CASE WHEN n.status = 'FP' THEN 0 ELSE 1 END) AS non_fp_count
    FROM ods_loancore_stg2.jet_lcs_ln_loan_note n
    INNER JOIN base_users b
        ON n.user_no = b.user_no
       AND n.created_time >= b.reg_time
    WHERE n.del_flag = 0
    GROUP BY n.user_no
),

loan_count_one AS (
    SELECT
        n.user_no,
        COUNT(DISTINCT n.loan_note_no) AS loan_sign_num
    FROM ods_loancore_stg2.jet_lcs_ln_loan_note n
    INNER JOIN base_users b
        ON n.user_no = b.user_no
       AND n.created_time >= b.reg_time
    GROUP BY n.user_no
),

income_verify_one AS (
    SELECT
        v.user_no,
        CASE
            WHEN MAX(CASE WHEN v.need_income = 'Y' THEN 1 ELSE 0 END) = 1
            THEN 'Y'
            WHEN MAX(CASE WHEN v.need_income = 'N' THEN 1 ELSE 0 END) = 1
            THEN 'N'
            ELSE NULL
        END AS need_income
    FROM ods_product_stg2.jet_lps_lps_flow_income_verify v
    INNER JOIN base_users b
        ON v.user_no = b.user_no
       AND v.created_time >= b.reg_time
    GROUP BY v.user_no
),

is_income_one AS (
    SELECT i.user_no, i.auth_result
    FROM dw_product_stg2.dwd_product_user_tag_user_income i
    INNER JOIN base_users b
        ON i.user_no = b.user_no
),

ob_one AS (
    SELECT
        o.user_no,
        'Y' AS ob_start,
        CASE WHEN o.flow_status = 'COMPLETED' THEN 'Y' ELSE 'N' END AS ob_submit,
        CASE WHEN o.flow_result = 'SUCCESS' THEN 'Y' ELSE 'N' END AS ob_pass
    FROM dw_product_stg2.dwd_product_user_tag_ob o
    INNER JOIN base_users b
        ON o.user_no = b.user_no
),

outbound_call_one AS (
    SELECT
        o.user_no,
        o.latest_callback_time,
        o.call_state
    FROM dw_product_stg2.dwd_product_user_tag_outbound_call o
    INNER JOIN base_users b
        ON o.user_no = b.user_no
),

app_event_one AS (
    SELECT
        d.user_no,
        d.app_open_time_latest,
        d.app_open_cnt_7d,
        d.app_open_cnt_15d
    FROM dw_product_stg2.dwd_product_user_tag_app_event d
    INNER JOIN base_users b
        ON d.user_no = b.user_no
)

SELECT
    b.user_no,
    TIMESTAMPDIFF(YEAR, b.birth_date, CURDATE()) AS age,
    COALESCE(b.gender, '') AS gender,
    COALESCE(ue.marital_status, '') AS marital_status,
    COALESCE(ue.occupation, '') AS occupation,
    COALESCE(ue.job_position, '') AS job_position,
    TRY_CAST(
        ROUND(
            CASE
                WHEN ue.net_monthly_income IS NOT NULL THEN ue.net_monthly_income
                WHEN ue.gross_annual_income IS NOT NULL AND TRIM(CAST(ue.job_position AS STRING)) IN ('5003', '5004', '5005', '5009')
                THEN ue.gross_annual_income / 12
                ELSE NULL
            END,
            0
        ) AS BIGINT
    ) AS monthly_income,
    COALESCE(ra.utm_source_new, '') AS reg_utm_source,
    COALESCE(ra.client_type_detail, '') AS reg_client_type,
    COALESCE(ca.comp_utm_source, '') AS comp_utm_source,
    COALESCE(ca.comp_client_type, '') AS comp_client_type,
    COALESCE(rg.referrer_group, '') AS referrer_group,
    COALESCE(ph.device_brand, '') AS phone_type,
    b.reg_time,
    kl.kyc_start_time,
    cr.comp_time,
    CASE
        WHEN cr.user_no IS NULL
        THEN IF(
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 60), 0) > 43200,
            43210,
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 60), 0)
        )
        ELSE NULL
    END AS reg_to_comp_minutes,
    CASE
        WHEN cr.user_no IS NULL
        THEN FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 86400)
        ELSE NULL
    END AS reg_to_comp_day,
    CASE
        WHEN kl.kyc_start_time IS NULL
        THEN IF(
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 60), 0) > 43200,
            43210,
            TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 60), 0) AS INT)
        )
        ELSE NULL
    END AS reg_to_kyc_minutes,
    CASE
        WHEN kl.kyc_start_time IS NOT NULL
         AND cr.comp_time IS NULL
        THEN IF(
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, kl.kyc_start_time, NOW()) / 60), 0) > 43200,
            43210,
            TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, kl.kyc_start_time, NOW()) / 60), 0) AS INT)
        )
        ELSE NULL
    END AS kyc_to_comp_minutes,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
         AND dr.loan_sign_time IS NULL
        THEN IF(
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 60), 0) > 43200,
            43210,
            TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 60), 0) AS INT)
        )
        ELSE NULL
    END AS credit_to_loan_minutes,
    TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, b.reg_time, NOW()) / 86400), 0) AS INT)
        AS reg_to_now_days,
    CASE
        WHEN kl.kyc_start_time IS NOT NULL
        THEN TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, kl.kyc_start_time, NOW()) / 86400), 0) AS INT)
        ELSE NULL
    END AS kyc_to_now_days,
    COALESCE(ma.is_auth_agree, '') AS is_auth_agree,
    COALESCE(CASE WHEN fp.personal_time IS NOT NULL THEN 'Y' ELSE 'N' END
       , '') AS personal_time_status,
    COALESCE(CASE WHEN fp.work_time IS NOT NULL THEN 'Y' ELSE 'N' END
       , '') AS work_time_status,
    COALESCE(CASE WHEN fp.family_time IS NOT NULL THEN 'Y' ELSE 'N' END
       , '') AS family_time_status,
    COALESCE(COALESCE(oo.is_cert_start, 'N'), '') AS is_cert_start,
    COALESCE(oo.is_cert_comp, '') AS is_cert_comp,
    COALESCE(kl.cert_auth_result, '') AS cert_auth_result,
    COALESCE(COALESCE(oo.is_face_start, 'N'), '') AS is_face_start,
    COALESCE(kl.face_comparison_result, '') AS face_comparison_result,
    COALESCE(kl.is_kyc_completed, '') AS is_kyc_completed,
    COALESCE(kl.is_kyc_success, '') AS is_kyc_success,
    COALESCE(kl.is_kyc_confirmed, '') AS is_kyc_confirmed,
    COALESCE(COALESCE(ib.is_iban_no_start, 'N'), '') AS is_iban_no_start,
    COALESCE(ib.is_iban_no_pass, '') AS is_iban_no_pass,
    COALESCE(CASE
        WHEN fp.has_iban_time = 1 THEN 'Y'
        WHEN isc.user_no IS NOT NULL THEN 'N'
        ELSE NULL
    END, '') AS is_iban_comp,
    COALESCE(b.red_flag, '') AS red_flag,
    COALESCE(cr.credit_status, '') AS credit_status,
    TRY_CAST(fp.apply_amount AS INT) AS apply_amount,
    TRY_CAST(cr.credit_line AS INT) AS credit_line,
    TRY_CAST(cr.credit_confirm_amount AS INT) AS credit_confirm_amount,
    TRY_CAST(cl.available_amount AS INT) AS available_amount,
    TRY_CAST(cl.frozen_amount AS INT) AS frozen_amount,
    FLOOR(
        COALESCE(dr.signed_loan_amount, 0)
        / NULLIF(cr.credit_confirm_amount, 0) * 100
    ) AS credit_utilization_rate,
    COALESCE(CASE
        WHEN cr.credit_line > fp.apply_amount THEN 'I'
        WHEN cr.credit_line = fp.apply_amount THEN 'E'
        WHEN cr.credit_line < fp.apply_amount THEN 'D'
        ELSE NULL
    END, '') AS credit_apply_cmp,
    COALESCE(CASE
        WHEN cr.credit_status = 'A'
         AND cr.credit_confirm_amount IS NULL THEN 'Unconfirm'
        WHEN cr.credit_confirm_amount = cr.credit_line THEN 'EQ'
        WHEN cr.credit_confirm_amount < cr.credit_line THEN 'LE'
        ELSE NULL
    END, '') AS confirm_apply_cmp,
    COALESCE(LEFT(rk.custGroup_new, 1), '') AS custGroup_new_JC,
    TRY_CAST(TRIM(CAST(rk.risk_score AS STRING)) AS INT) AS risk_score_CM,
    TRY_CAST(
        TRUNCATE(
            TRY_CAST(
                TRIM(CAST(rk.scoreBackup AS STRING)) AS DECIMAL(38, 18)
            ),
            0
        ) AS INT
    ) AS scoreBackup_JC,
    cr.credit_pass_time,
    cr.credit_reject_time,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
        THEN TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 86400), 0) AS INT)
        ELSE NULL
    END AS credit_pass_days,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
         AND fp.loan_start_time IS NULL
        THEN IF(
            GREATEST(TIMESTAMPDIFF(MINUTE, cr.credit_pass_time, NOW()), 0) > 43200,
            43210,
            GREATEST(TIMESTAMPDIFF(MINUTE, cr.credit_pass_time, NOW()), 0)
        )
        ELSE NULL
    END AS credit_to_loanstart_minutes,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
         AND fp.loan_start_time IS NULL
        THEN GREATEST(
            FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 86400),
            0
        )
        ELSE NULL
    END AS credit_to_loanstart_day,
    CASE
        WHEN cr.credit_confirm_time IS NOT NULL
         AND fp.loan_start_time IS NULL
        THEN TRY_CAST(
            GREATEST(
                FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_confirm_time, NOW()) / 60),
                0
            ) AS BIGINT
        )
        ELSE NULL
    END AS confirm_to_loan_start_minutes,
    CASE
        WHEN cr.credit_confirm_time IS NOT NULL
         AND fp.loan_start_time IS NULL
        THEN TRY_CAST(
            GREATEST(
                FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_confirm_time, NOW()) / 86400),
                0
            ) AS BIGINT
        )
        ELSE NULL
    END AS confirm_to_loan_start_day,
    CASE
        WHEN cr.credit_status = 'A'
         AND cr.appr_finished_time IS NOT NULL
         AND COALESCE(dr.signed_draw_count, 0) = 0
        THEN GREATEST(
            FLOOR(TIMESTAMPDIFF(SECOND, cr.appr_finished_time, NOW()) / 86400),
            0
        )
        ELSE NULL
    END AS credit_to_sign_day,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
         AND dr.loan_risk_time IS NULL
        THEN IF(
            GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 60), 0) > 43200,
            43210,
            TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 60), 0) AS INT)
        )
        ELSE NULL
    END AS credit_to_loanrisk_minutes,
    COALESCE(CASE
        WHEN abu.user_no IS NOT NULL THEN NULL
        WHEN cr.credit_pass_time IS NULL THEN NULL
        WHEN COALESCE(dr.signed_draw_count, 0) = 0 THEN 'Undrawn'
        WHEN COALESCE(ls.loan_note_count, 0) > 0
         AND COALESCE(ls.non_fp_count, 0) = 0 THEN 'Drawn-Settled'
        ELSE 'Drawn-Unettled'
    END, '') AS current_loan_status,
    CASE WHEN abu.user_no IS NOT NULL THEN 'Y' ELSE 'N' END AS is_ban_restrict,
    TRY_CAST(dr.first_sign_amount AS INT) AS first_sign_amount,
    COALESCE(lc.loan_sign_num, 0) AS loan_sign_num,
  ae.app_open_time_latest,
    fp.loan_start_time,
    dr.loan_risk_time,
    dr.appr_finished_time AS loan_risk_appr_time,
    COALESCE(dr.credit_status, '') AS loan_risk_appr_result,
    dr.loan_sign_time,
    COALESCE(CASE
        WHEN fp.has_lr_flow = 1 AND iv.need_income = 'Y' THEN 'Y'
        WHEN fp.has_lr_flow = 1 AND iv.need_income = 'N' THEN 'N'
        WHEN fp.has_lr_flow = 1 AND iv.user_no IS NULL THEN 'N'
        ELSE NULL
    END, '') AS is_need,
    COALESCE(CASE WHEN ii.user_no IS NOT NULL THEN 'Y' ELSE 'N' END, '') AS is_start,
    COALESCE(CASE
        WHEN ii.user_no IS NULL THEN NULL
        WHEN ii.auth_result IN ('OK', 'KO') THEN 'Y'
        ELSE 'N'
    END, '') AS is_submit,
    COALESCE(CASE
        WHEN ii.user_no IS NULL OR ii.auth_result IS NULL THEN NULL
        WHEN ii.auth_result = 'OK' THEN 'Y'
        ELSE 'N'
    END, '') AS is_pass,
    COALESCE(COALESCE(ob.ob_start, 'N'), '') AS ob_start,
    COALESCE(ob.ob_submit, '') AS ob_submit,
    COALESCE(ob.ob_pass, '') AS ob_pass,
    COALESCE(ae.app_open_cnt_7d, 0) AS app_open_cnt_7d,
    COALESCE(ae.app_open_cnt_15d, 0) AS app_open_cnt_15d,
    CASE
        WHEN oc.user_no IS NULL THEN 999
        WHEN oc.latest_callback_time IS NULL THEN 888
        ELSE oc.call_state
    END AS outbound_call_state,
    NOW() AS etl_update_time,
    COALESCE(NULLIF(TRIM(ml.score_credit_apply_all_Level_v1),''),'-1') AS score_credit_apply_all_Level_v1,
    COALESCE(ml.score_credit_apply_all_Score_v1,CAST(-1 AS DECIMAL(18,8))) AS score_credit_apply_all_Score_v1,
    COALESCE(os.supplement_status, '') AS ob_supplement_status,
    CASE
        WHEN os.supplement_status = 'WAITING'
         AND os.credit_status = 'S'
         AND NOW() >= os.start_time
         AND NOW() < os.expire_time
         AND DATEDIFF(CURDATE(), DATE(os.start_time)) BETWEEN 0 AND 7
        THEN CAST(DATEDIFF(CURDATE(), DATE(os.start_time)) AS INT)
        ELSE NULL
    END AS ob_supplement_day
FROM base_users b
LEFT JOIN user_ext_one ue
    ON b.user_no = ue.user_no
LEFT JOIN reg_attr_one ra
    ON b.user_no = ra.user_no
LEFT JOIN comp_attr_one ca
    ON b.user_no = ca.user_no
LEFT JOIN flow_pre_one fp
    ON b.user_no = fp.user_no
LEFT JOIN referrer_group_one rg
    ON b.user_no = rg.user_no
LEFT JOIN phone_one ph
    ON b.user_no = ph.user_no
LEFT JOIN credit_one cr
    ON b.user_no = cr.user_no
LEFT JOIN marketing_auth_one ma
    ON b.user_no = ma.user_no
LEFT JOIN onfido_one oo
    ON b.user_no = oo.user_no
LEFT JOIN user_kyc_one kl
    ON b.user_no = kl.user_no
LEFT JOIN iban_start_condition isc
    ON b.user_no = isc.user_no
LEFT JOIN iban_one ib
    ON b.user_no = ib.user_no
LEFT JOIN credit_limit_one cl
    ON b.user_no = cl.user_no
LEFT JOIN draw_one dr
    ON b.user_no = dr.user_no
LEFT JOIN risk_one rk
    ON b.user_no = rk.userno
LEFT JOIN active_ban_users abu
    ON b.user_no = abu.user_no
LEFT JOIN loan_status_one ls
    ON b.user_no = ls.user_no
LEFT JOIN loan_count_one lc
    ON b.user_no = lc.user_no
LEFT JOIN income_verify_one iv
    ON b.user_no = iv.user_no
LEFT JOIN is_income_one ii
    ON b.user_no = ii.user_no
LEFT JOIN ob_one ob
    ON b.user_no = ob.user_no
LEFT JOIN outbound_call_one oc
    ON b.user_no = oc.user_no
LEFT JOIN app_event_one ae
    ON b.user_no = ae.user_no
LEFT JOIN ob_supplement_one os
    ON b.user_no = os.user_no
LEFT JOIN market_level_one ml
    ON b.user_no = ml.user_no




