-- OB补件：会话时区须为Europe/Rome；旧OB行为字段保持原口径。
-- Stg2 测试环境：标签宽表建表及调度语句
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2。

-- 仅在空表首次初始化或重建主表后执行一次；已有正式数据时不要重复执行。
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
    `model_ato_loanamt_all_level`,
    `model_ato_loanamt_google_level`,
    `model_ato_loanamt_meta_level`,
    `score_credit_apply_all_level`,
    `score_credit_apply_google_level`,
    `score_credit_apply_meta_level`,
    `ob_supplement_status`,
    `ob_supplement_day`,
    `ob_supplement_start_time`
)
WITH
-- ========== 一次性初始化窗口：回灌2026-01-01以来注册的全部用户 ==========
run_window AS (
    SELECT
        CAST('2026-01-01 00:00:00' AS DATETIME) AS window_start,
        NOW() AS window_end
),
-- ========== 汇总所有来源表最近发生变化的用户，每批只重算这些用户 ========== 
changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM (
        SELECT u.user_no
        FROM ods_product_stg2.jet_ucs_lps_user u CROSS JOIN run_window w
        WHERE COALESCE(u.updated_time, u.created_time) >= w.window_start
          AND COALESCE(u.updated_time, u.created_time) < w.window_end
        UNION ALL
        SELECT e.user_no
        FROM ods_product_stg2.jet_ucs_lps_user_ext e CROSS JOIN run_window w
        WHERE COALESCE(e.updated_time, e.created_time) >= w.window_start
          AND COALESCE(e.updated_time, e.created_time) < w.window_end
        UNION ALL
        SELECT i.user_no
        FROM dw_product_stg2.dwd_lps_user_income i CROSS JOIN run_window w
        WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
          AND COALESCE(i.updated_time, i.created_time) < w.window_end
        UNION ALL
        SELECT a.user_no
        FROM dw_market_stg2.dm_user_register_attribution a CROSS JOIN run_window w
        WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
          AND COALESCE(a.updated_time, a.created_time) < w.window_end
        UNION ALL
        SELECT a.user_no
        FROM ods_market_stg2.jet_mos_mos_user_complete_attribution a CROSS JOIN run_window w
        WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
          AND COALESCE(a.updated_time, a.created_time) < w.window_end
        UNION ALL
        SELECT p.user_no
        FROM dw_product_stg2.dwd_lps_flow_pre p CROSS JOIN run_window w
        WHERE COALESCE(p.updated_time, p.created_time) >= w.window_start
          AND COALESCE(p.updated_time, p.created_time) < w.window_end
        UNION ALL
        /* web_source分组变化触发 */
        SELECT u.user_no
        FROM ods_product_stg2.jet_lps_lps_web_source ws CROSS JOIN run_window w
        INNER JOIN ods_product_stg2.jet_ucs_lps_user u ON ws.inner_device_id = u.inner_device_id
        WHERE u.inner_device_id IS NOT NULL AND u.inner_device_id <> ''
          AND COALESCE(ws.updated_time, ws.created_time) >= w.window_start
          AND COALESCE(ws.updated_time, ws.created_time) < w.window_end
        UNION ALL
        SELECT l.user_no
        FROM ods_product_stg2.jet_ucs_lps_login_log l CROSS JOIN run_window w
        WHERE COALESCE(l.updated_time, l.created_time) >= w.window_start
          AND COALESCE(l.updated_time, l.created_time) < w.window_end
        UNION ALL
        SELECT a.user_no
        FROM ods_product_stg2.jet_ucs_ucs_user_agent_info a CROSS JOIN run_window w
        WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
          AND COALESCE(a.updated_time, a.created_time) < w.window_end
        UNION ALL
        SELECT c.user_no
        FROM ods_product_stg2.jet_lps_lps_flow_credit c CROSS JOIN run_window w
        WHERE COALESCE(c.updated_time, c.created_time) >= w.window_start
          AND COALESCE(c.updated_time, c.created_time) < w.window_end
        UNION ALL
        SELECT m.user_no
        FROM ods_product_stg2.jet_lps_lps_marketing_auth_log m CROSS JOIN run_window w
        WHERE COALESCE(m.updated_time, m.created_time) >= w.window_start
          AND COALESCE(m.updated_time, m.created_time) < w.window_end
        UNION ALL
        SELECT o.user_no
        FROM ods_product_stg2.jet_lps_lps_onfido_callback o CROSS JOIN run_window w
        WHERE o.created_time >= w.window_start AND o.created_time < w.window_end
        UNION ALL
        SELECT k.user_no
        FROM ods_product_stg2.jet_lps_lps_user_kyc k CROSS JOIN run_window w
        WHERE COALESCE(k.updated_time, k.created_time) >= w.window_start
          AND COALESCE(k.updated_time, k.created_time) < w.window_end
        UNION ALL
        SELECT i.user_no
        FROM ods_product_stg2.jet_lps_lps_user_iban i CROSS JOIN run_window w
        WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
          AND COALESCE(i.updated_time, i.created_time) < w.window_end
        UNION ALL
        SELECT l.user_no
        FROM ods_loancore_stg2.jet_ams_cl_credit_limit l CROSS JOIN run_window w
        -- 到期当天仍有效；次日零点到期，即使业务记录未更新也需刷新。
        WHERE (
                COALESCE(l.updated_time, l.created_time) >= w.window_start
            AND COALESCE(l.updated_time, l.created_time) < w.window_end
        )
           OR (
                DATE_ADD(l.expire_date, INTERVAL 1 DAY) >= w.window_start
            AND DATE_ADD(l.expire_date, INTERVAL 1 DAY) < w.window_end
        )
        UNION ALL
        SELECT d.user_no
        FROM ods_product_stg2.jet_lps_lps_flow_drawdown d CROSS JOIN run_window w
        WHERE COALESCE(d.updated_time, d.created_time) >= w.window_start
          AND COALESCE(d.updated_time, d.created_time) < w.window_end
        UNION ALL
        SELECT r.userno AS user_no
        FROM dw_risk.riskpolicy_onboarding_base_yhl r CROSS JOIN run_window w
        -- 风控表当前没有可确认的 updated_time，按窗口涉及的自然日保守重算。
        WHERE r.date_appl1 >= DATE(w.window_start)
          AND r.date_appl1 < DATE_ADD(DATE(w.window_end), INTERVAL 1 DAY)
        UNION ALL
        SELECT n.user_no
        FROM ods_loancore_stg2.jet_lcs_ln_loan_note n CROSS JOIN run_window w
        WHERE COALESCE(n.updated_time, n.created_time) >= w.window_start
          AND COALESCE(n.updated_time, n.created_time) < w.window_end
        UNION ALL
        SELECT v.user_no
        FROM ods_product_stg2.jet_lps_lps_flow_income_verify v CROSS JOIN run_window w
        WHERE COALESCE(v.updated_time, v.created_time) >= w.window_start
          AND COALESCE(v.updated_time, v.created_time) < w.window_end
        UNION ALL
        SELECT i.user_no
        FROM ods_product_stg2.jet_lps_lps_user_income i CROSS JOIN run_window w
        WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
          AND COALESCE(i.updated_time, i.created_time) < w.window_end
        UNION ALL
        SELECT o.user_no
        FROM ods_product_stg2.jet_lps_lps_ob_main o CROSS JOIN run_window w
        WHERE COALESCE(o.updated_time, o.created_time) >= w.window_start
          AND COALESCE(o.updated_time, o.created_time) < w.window_end
        UNION ALL
        SELECT e.user_no
        FROM ods_product_stg2.jet_lps_lps_report_event e CROSS JOIN run_window w
        WHERE e.created_time >= w.window_start AND e.created_time < w.window_end
        UNION ALL
        SELECT o.user_no
        FROM ods_ops_stg2.jet_crm_outbound_call_record o CROSS JOIN run_window w
        WHERE (
                COALESCE(o.updated_time, o.created_time) >= w.window_start
            AND COALESCE(o.updated_time, o.created_time) < w.window_end
        )
           OR (
                o.callback_time >= w.window_start
            AND o.callback_time < w.window_end
        )
        UNION ALL
        -- 模型特征变更触发：不筛del_flag/feature_key/model_code，软删或改键也需清理旧等级。
        SELECT f.user_no
        FROM ods_market_stg2.jet_mos_mos_user_model_feature f CROSS JOIN run_window w
        WHERE (
                COALESCE(f.updated_time, f.created_time) >= w.window_start
            AND COALESCE(f.updated_time, f.created_time) < w.window_end
        ) OR (
                f.sync_time >= w.window_start
            AND f.sync_time < w.window_end
        )
    ) delta
    WHERE user_no IS NOT NULL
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

market_level_ranked AS (
    SELECT
        f.user_no, f.model_code, f.feature_key, f.feature_value,
        ROW_NUMBER() OVER (
            PARTITION BY f.user_no, f.model_code, f.feature_key
            ORDER BY COALESCE(f.updated_time, f.created_time) DESC,
                     f.created_time DESC, f.id DESC
        ) AS rn
    FROM ods_market_stg2.jet_mos_mos_user_model_feature f
    INNER JOIN base_users b ON f.user_no = b.user_no
    WHERE f.feature_key = 'MarketLevel'
      AND f.model_version = 'v1'
      AND f.del_flag = 0
      AND f.model_code IN ('model_ato_loanamt_all', 'model_ato_loanamt_google', 'model_ato_loanamt_meta', 'score_credit_apply_all', 'score_credit_apply_google', 'score_credit_apply_meta')
),
-- rn=1已唯一：此处MAX只负责行转列，不参与多条记录的取舍。
-- OB补件：限定当前授信申请；不把用户历史申请的补件拼到当前申请。
obs_credit_ranked AS (
    SELECT c.user_no, c.apply_req_no, c.credit_status,
           ROW_NUMBER() OVER (
               PARTITION BY c.user_no
               ORDER BY COALESCE(c.updated_time, c.appr_finished_time, c.created_time) DESC,
                        c.created_time DESC, c.apply_req_no DESC
           ) AS rn
    FROM ods_product_stg2.jet_lps_lps_flow_credit c
    INNER JOIN base_users b
        ON c.user_no = b.user_no AND c.created_time >= b.reg_time
),
obs_ranked AS (
    SELECT s.user_no, s.apply_req_no, c.credit_status,
           s.status AS supplement_status,
           s.created_time AS start_time, s.expire_time,
           ROW_NUMBER() OVER (
               PARTITION BY s.user_no
               ORDER BY COALESCE(s.updated_time, s.created_time) DESC, s.id DESC
           ) AS rn
    FROM ods_product_stg2.jet_lps_lps_flow_credit_supplement s
    INNER JOIN obs_credit_ranked c
        ON s.user_no = c.user_no AND s.apply_req_no = c.apply_req_no AND c.rn = 1
    WHERE s.del_flag = 0 AND s.supplement_type = 'OB'
),
ob_supplement_one AS (
    SELECT user_no, apply_req_no, credit_status, supplement_status, start_time, expire_time
    FROM obs_ranked
    WHERE rn = 1
),

market_level_one AS (
    SELECT
        f.user_no,
    MAX(CASE WHEN f.model_code = 'model_ato_loanamt_all' THEN f.feature_value END) AS model_ato_loanamt_all_level,
    MAX(CASE WHEN f.model_code = 'model_ato_loanamt_google' THEN f.feature_value END) AS model_ato_loanamt_google_level,
    MAX(CASE WHEN f.model_code = 'model_ato_loanamt_meta' THEN f.feature_value END) AS model_ato_loanamt_meta_level,
    MAX(CASE WHEN f.model_code = 'score_credit_apply_all' THEN f.feature_value END) AS score_credit_apply_all_level,
    MAX(CASE WHEN f.model_code = 'score_credit_apply_google' THEN f.feature_value END) AS score_credit_apply_google_level,
    MAX(CASE WHEN f.model_code = 'score_credit_apply_meta' THEN f.feature_value END) AS score_credit_apply_meta_level
    FROM market_level_ranked f
    WHERE f.rn = 1
    GROUP BY f.user_no
),

user_ext_base AS (
    SELECT
        e.id,
        e.user_no,
        NULLIF(TRIM(CAST(e.marital_status AS STRING)), '') AS marital_status,
        NULLIF(TRIM(CAST(e.occupation AS STRING)), '') AS occupation,
        NULLIF(TRIM(CAST(e.job_position AS STRING)), '') AS job_position,
        TRY_CAST(TRIM(CAST(e.net_monthly_income AS STRING)) AS DECIMAL(18, 2))
            AS net_monthly_income,
        TRY_CAST(TRIM(CAST(e.gross_annual_income AS STRING)) AS DECIMAL(18, 2))
            AS gross_annual_income,
        COALESCE(e.updated_time, e.created_time) AS sort_time
    FROM ods_product_stg2.jet_ucs_lps_user_ext e
    INNER JOIN base_users b
        ON e.user_no = b.user_no
    WHERE e.del_flag = 0
),

user_ext_latest_time AS (
    SELECT
        user_no,
        MAX(CASE WHEN marital_status IS NOT NULL THEN sort_time END)
            AS marital_status_time,
        MAX(CASE WHEN occupation IS NOT NULL THEN sort_time END)
            AS occupation_time,
        MAX(CASE WHEN job_position IS NOT NULL THEN sort_time END)
            AS job_position_time,
        MAX(CASE WHEN net_monthly_income IS NOT NULL THEN sort_time END)
            AS net_monthly_income_time,
        MAX(CASE WHEN gross_annual_income IS NOT NULL THEN sort_time END)
            AS gross_annual_income_time
    FROM user_ext_base
    GROUP BY user_no
),

user_ext_latest_id AS (
    SELECT
        e.user_no,
        MAX(CASE
            WHEN e.marital_status IS NOT NULL
             AND e.sort_time = t.marital_status_time THEN e.id
        END) AS marital_status_id,
        MAX(CASE
            WHEN e.occupation IS NOT NULL
             AND e.sort_time = t.occupation_time THEN e.id
        END) AS occupation_id,
        MAX(CASE
            WHEN e.job_position IS NOT NULL
             AND e.sort_time = t.job_position_time THEN e.id
        END) AS job_position_id,
        MAX(CASE
            WHEN e.net_monthly_income IS NOT NULL
             AND e.sort_time = t.net_monthly_income_time THEN e.id
        END) AS net_monthly_income_id,
        MAX(CASE
            WHEN e.gross_annual_income IS NOT NULL
             AND e.sort_time = t.gross_annual_income_time THEN e.id
        END) AS gross_annual_income_id
    FROM user_ext_base e
    INNER JOIN user_ext_latest_time t
        ON e.user_no = t.user_no
    GROUP BY e.user_no
),

user_ext_one AS (
    SELECT
        e.user_no,
        MAX(CASE WHEN e.id = i.marital_status_id THEN e.marital_status END)
            AS marital_status,
        MAX(CASE WHEN e.id = i.occupation_id THEN e.occupation END)
            AS occupation,
        MAX(CASE WHEN e.id = i.job_position_id THEN e.job_position END)
            AS job_position,
        MAX(CASE WHEN e.id = i.net_monthly_income_id THEN e.net_monthly_income END)
            AS net_monthly_income,
        MAX(CASE WHEN e.id = i.gross_annual_income_id THEN e.gross_annual_income END)
            AS gross_annual_income
    FROM user_ext_base e
    INNER JOIN user_ext_latest_id i
        ON e.user_no = i.user_no
    GROUP BY e.user_no
),

reg_attr_one AS (
    SELECT user_no, utm_source_new, client_type_detail
    FROM (
        SELECT
            a.user_no,
            a.utm_source_new,
            a.client_type_detail,
            ROW_NUMBER() OVER (
                PARTITION BY a.user_no
                ORDER BY COALESCE(a.updated_time, a.created_time) DESC
            ) AS rn
        FROM dw_market_stg2.dm_user_register_attribution a
        INNER JOIN base_users b
            ON a.user_no = b.user_no
    ) t
    WHERE rn = 1
),

-- 完件归因及完件客户载体仅取完件归因表，不使用注册归因兜底。
comp_attr_one AS (
    SELECT user_no, comp_utm_source, comp_client_type
    FROM (
        SELECT
            a.user_no,
            CASE
                WHEN a.organic_flag = 1 THEN 'Organic'
                WHEN a.utm_source IS NULL OR LOWER(a.utm_source) = '(not set)' THEN 'Organic'
                WHEN LOWER(a.utm_source) IN ('fb', 'facebook', 'facebook ads') THEN 'Facebook'
                WHEN LOWER(a.utm_source) IN ('google', 'googleadwords_int') THEN 'Google'
                ELSE a.utm_source
            END AS comp_utm_source,
            CASE
                WHEN a.user_agent LIKE '%com.eurodigitech.loan%' THEN 'Android_APP'
                WHEN a.user_agent LIKE '%JetCreditApp%' THEN 'iOS_APP'
                WHEN a.user_agent LIKE '%iPhone%'
                  OR a.user_agent LIKE '%iPad%'
                  OR a.user_agent LIKE '%iPod%'
                  OR a.user_agent LIKE '%Macintosh%' THEN 'iOS_H5'
                WHEN a.user_agent LIKE '%Android%' THEN 'Android_H5'
                ELSE 'OTHER'
            END AS comp_client_type,
            ROW_NUMBER() OVER (
                PARTITION BY a.user_no
                ORDER BY COALESCE(a.updated_time, a.created_time) DESC
            ) AS rn
        FROM ods_market_stg2.jet_mos_mos_user_complete_attribution a
        INNER JOIN base_users b
            ON a.user_no = b.user_no
    ) t
    WHERE rn = 1
),

flow_pre_one AS (
    SELECT
        user_no,
        apply_amount,
        personal_time,
        work_time,
        family_time,
        iban_time,
        client_type_detail
    FROM (
        SELECT
            p.user_no,
            TRY_CAST(
                TRIM(CAST(p.apply_amount AS STRING)) AS DECIMAL(18, 2)
            ) AS apply_amount,
            p.personal_time,
            p.work_time,
            p.family_time,
            p.iban_time,
            p.client_type_detail,
            ROW_NUMBER() OVER (
                PARTITION BY p.user_no
                ORDER BY COALESCE(p.updated_time, p.created_time) DESC
            ) AS rn
        FROM dw_product_stg2.dwd_lps_flow_pre p
        INNER JOIN base_users b
            ON p.user_no = b.user_no
        WHERE p.flow_type = 'AP'
    ) t
    WHERE rn = 1
),

loan_start_one AS (
    SELECT
        p.user_no,
        MAX(p.start_draw_time) AS loan_start_time
    FROM dw_product_stg2.dwd_lps_flow_pre p
    INNER JOIN base_users b
        ON p.user_no = b.user_no
    WHERE p.flow_type = 'LR'
      AND p.start_draw_time IS NOT NULL
    GROUP BY p.user_no
),

lr_flow_users AS (
    SELECT DISTINCT p.user_no
    FROM dw_product_stg2.dwd_lps_flow_pre p
    INNER JOIN base_users b
        ON p.user_no = b.user_no
    WHERE p.flow_type = 'LR'
),

referrer_group_one AS (
    SELECT b.user_no,
    /* referrer_group：ODS字段优先，空值或OV回退原逻辑 */
    CASE WHEN NULLIF(TRIM(wg.referrer_group), '') IS NOT NULL
          AND UPPER(TRIM(wg.referrer_group)) <> 'OV'
    THEN wg.referrer_group
    ELSE COALESCE(t.referrer_group, 'OV')
END AS referrer_group
    FROM base_users b
    LEFT JOIN (
        SELECT
            l.user_no,
            CASE
                /* APP 优先，不再区分页面类型和金额 */
                WHEN UPPER(TRIM(l.client_type)) IN ('ANDROID', 'IOS') THEN 'APP'

                ELSE CONCAT(
                    /* 包含 entry 时增加 PC-，否则不加前缀 */
                    CASE
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%entry%'
                            THEN 'PC-'
                        ELSE ''
                    END,

                    /* 页面分类：具体规则必须放在通用规则前面 */
                    CASE
                        /* 来源：product/referrer_group_rules.json；先匹配 preapply，再匹配基础页。 */
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-personale-preapply%' THEN 'D1C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-rapido-preapply%' THEN 'D2C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-finanziamento-preapply%' THEN 'D3C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-piccolo-preapply%' THEN 'D4C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-3000-preapply%' THEN 'D5C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-1000-6000-preapply%' THEN 'D6C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-personale%' THEN 'D1'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-rapido%' THEN 'D2'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-finanziamento%' THEN 'D3'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-piccolo%' THEN 'D4'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-3000%' THEN 'D5'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-1000-6000%' THEN 'D6'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-veloce%'
                          OR LOWER(COALESCE(l.landing_url, '')) LIKE '%meta-landing%' THEN 'A'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-a-rate%'
                          OR LOWER(COALESCE(l.landing_url, '')) LIKE '%loan-selector-landing%' THEN 'B'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-online/prestito-breve-preapply%' THEN 'C1'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-preapply%'
                          OR LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-online/preapply%' THEN 'C'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-online/richiesta-ricevuta%'
                          OR LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-online/scarica-app%' THEN 'WJ'
                        WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%prestito-eapply%' THEN 'E'
                        ELSE 'OV'
                    END,

                    /* 提取类似 1000-euro 的四位数字 */
                    CASE
                        WHEN REGEXP_EXTRACT(
                            LOWER(COALESCE(l.landing_url, '')),
                            '(^|[^0-9])([0-9]{4})-euro',
                            2
                        ) <> ''
                        THEN CONCAT(
                            '-',
                            REGEXP_EXTRACT(
                                LOWER(COALESCE(l.landing_url, '')),
                                '(^|[^0-9])([0-9]{4})-euro',
                                2
                            )
                        )
                        ELSE ''
                    END
                )
            END AS referrer_group,
            ROW_NUMBER() OVER (
                PARTITION BY l.user_no
                ORDER BY l.login_time DESC, l.id DESC
            ) AS rn
        FROM ods_product_stg2.jet_ucs_lps_login_log l
        INNER JOIN base_users b
            ON l.user_no = b.user_no
        WHERE l.del_flag = 0
          AND l.register_flag = 1
          AND l.success_flag = 1
    ) t ON b.user_no = t.user_no AND t.rn = 1
    LEFT JOIN (
SELECT user_no, referrer_group
FROM (
    SELECT u.user_no, w.referrer_group,
           ROW_NUMBER() OVER (
               PARTITION BY u.user_no ORDER BY w.created_time DESC, w.id DESC
           ) AS web_rn
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN base_users affected ON u.user_no = affected.user_no
    INNER JOIN ods_product_stg2.jet_lps_lps_web_source w
        ON u.inner_device_id = w.inner_device_id
    WHERE u.inner_device_id IS NOT NULL AND u.inner_device_id <> ''
) web_ranked
WHERE web_rn = 1
    ) wg ON b.user_no = wg.user_no
),

iban_completion AS (
    SELECT
        p.user_no,
        MAX(CASE WHEN p.iban_time IS NOT NULL THEN 1 ELSE 0 END) AS has_iban_time
    FROM dw_product_stg2.dwd_lps_flow_pre p
    INNER JOIN base_users b
        ON p.user_no = b.user_no
    GROUP BY p.user_no
),

phone_one AS (
    SELECT user_no, device_brand
    FROM (
        SELECT
            p.user_no,
            p.device_brand,
            ROW_NUMBER() OVER (
                PARTITION BY p.user_no
                ORDER BY COALESCE(p.updated_time, p.created_time) DESC
            ) AS rn
        FROM ods_product_stg2.jet_ucs_ucs_user_agent_info p
        INNER JOIN base_users b
            ON p.user_no = b.user_no
    ) t
    WHERE rn = 1
),

credit_one AS (
    SELECT
        user_no,
        apply_req_no,
        comp_time,
        credit_status,
        appr_finished_time,
        credit_pass_time,
        credit_reject_time
    FROM (
        SELECT
            c.user_no,
            c.apply_req_no,
            c.created_time AS comp_time,
            c.credit_status,
            c.appr_finished_time,
            MAX(CASE WHEN c.credit_status = 'A' THEN c.appr_finished_time END)
                OVER (PARTITION BY c.user_no) AS credit_pass_time,
            MAX(CASE WHEN c.credit_status = 'D' THEN c.appr_finished_time END)
                OVER (PARTITION BY c.user_no) AS credit_reject_time,
            ROW_NUMBER() OVER (
                PARTITION BY c.user_no
                ORDER BY COALESCE(c.updated_time, c.appr_finished_time, c.created_time) DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_flow_credit c
        INNER JOIN base_users b
            ON c.user_no = b.user_no
           AND c.created_time >= b.reg_time
    ) t
    WHERE rn = 1
),

credit_line_one AS (
    SELECT user_no, credit_line
    FROM (
        SELECT
            c.user_no,
            TRY_CAST(
                TRIM(CAST(c.credit_line AS STRING)) AS DECIMAL(18, 2)
            ) AS credit_line,
            ROW_NUMBER() OVER (
                PARTITION BY c.user_no
                ORDER BY c.updated_time DESC, c.created_time DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_flow_credit c
        INNER JOIN base_users b
            ON c.user_no = b.user_no
           AND c.created_time >= b.reg_time
    ) t
    WHERE rn = 1
),

credit_confirm_one AS (
    SELECT user_no, credit_confirm_amount, credit_confirm_time
    FROM (
        SELECT
            c.user_no,
            TRY_CAST(
                TRIM(CAST(c.credit_confirm_amount AS STRING)) AS DECIMAL(18, 2)
            ) AS credit_confirm_amount,
            c.credit_comfirm_time AS credit_confirm_time,
            ROW_NUMBER() OVER (
                PARTITION BY c.user_no
                ORDER BY
                    CASE WHEN c.credit_comfirm_time IS NULL THEN 1 ELSE 0 END,
                    c.credit_comfirm_time DESC,
                    c.updated_time DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_flow_credit c
        INNER JOIN base_users b
            ON c.user_no = b.user_no
           AND c.created_time >= b.reg_time
    ) t
    WHERE rn = 1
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
        o.user_no,
        CASE
            WHEN MAX(CASE WHEN kc.user_no IS NOT NULL THEN 1 ELSE 0 END) = 0
            THEN NULL
            WHEN MAX(CASE
                WHEN kc.user_no IS NOT NULL
                 AND o.definition_id LIKE '%upload_document_photo%' THEN 1 ELSE 0
            END) = 1 THEN 'Y' ELSE 'N'
        END AS is_cert_start,
        CASE
            WHEN MAX(CASE WHEN kc.user_no IS NOT NULL THEN 1 ELSE 0 END) = 0
            THEN NULL
            WHEN MAX(CASE
                WHEN kc.user_no IS NOT NULL
                 AND o.action = 'workflow_run.completed'
                THEN 1 ELSE 0
            END) = 1 THEN 'Y'
            ELSE 'N'
        END AS is_cert_comp,
        CASE
            WHEN MAX(CASE
                WHEN o.definition_id LIKE '%upload_face_motion%' THEN 1 ELSE 0
            END) = 1 THEN 'Y' ELSE 'N'
        END AS is_face_start
    FROM ods_product_stg2.jet_lps_lps_onfido_callback o
    INNER JOIN base_users b
        ON o.user_no = b.user_no
       AND o.created_time >= b.reg_time
    LEFT JOIN (
        SELECT DISTINCT user_no, collect_req_no
        FROM ods_product_stg2.jet_lps_lps_user_kyc
        WHERE scenario = 'combine'
          AND del_flag = 0
          AND collect_req_no IS NOT NULL
    ) kc
        ON o.user_no = kc.user_no
       AND o.collect_req_no = kc.collect_req_no
    GROUP BY o.user_no
),

-- 最新认证记录允许结果为空，不能先过滤非空再排序。
kyc_results_ranked AS (
    SELECT k.user_no, k.cert_auth_result, k.face_comparison_result,
           ROW_NUMBER() OVER (
               PARTITION BY k.user_no
               ORDER BY k.created_time DESC, k.id DESC
           ) AS rn
    FROM ods_product_stg2.jet_lps_lps_user_kyc k
    INNER JOIN base_users b ON k.user_no = b.user_no
    WHERE k.scenario = 'combine' AND k.del_flag = 0
),
kyc_results_latest AS (
    SELECT user_no, cert_auth_result, face_comparison_result
    FROM kyc_results_ranked
    WHERE rn = 1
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
        user_no,
        'Y' AS is_iban_no_start,
        CASE
            WHEN status = 'PASS' THEN 'Y'
            WHEN status = 'AUTH_FAIL' THEN 'N'
            ELSE NULL
        END AS is_iban_no_pass
    FROM (
        SELECT
            i.user_no,
            i.status,
            ROW_NUMBER() OVER (
                PARTITION BY i.user_no
                ORDER BY COALESCE(i.updated_time, i.created_time) DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_user_iban i
        INNER JOIN base_users b
            ON i.user_no = b.user_no
           AND i.created_time >= b.reg_time
    ) t
    WHERE rn = 1
),

credit_limit_one AS (
    SELECT user_no, available_amount, frozen_amount
    FROM (
        SELECT
            l.user_no,
            CASE
            WHEN l.expire_date < CURDATE() THEN CAST(0 AS DECIMAL(18, 2))
            ELSE TRY_CAST(TRIM(CAST(l.available_amount AS STRING)) AS DECIMAL(18, 2))
        END AS available_amount,
            TRY_CAST(
                TRIM(CAST(l.frozen_amount AS STRING)) AS DECIMAL(18, 2)
            ) AS frozen_amount,
            ROW_NUMBER() OVER (
                PARTITION BY l.user_no
                ORDER BY COALESCE(l.updated_time, l.created_time) DESC
            ) AS rn
        FROM ods_loancore_stg2.jet_ams_cl_credit_limit l
        INNER JOIN base_users b
            ON l.user_no = b.user_no
           AND l.created_time >= b.reg_time
    ) t
    WHERE rn = 1
),

draw_rows AS (
    SELECT
        d.user_no,
        d.created_time,
        d.updated_time,
        d.contact_sign_time,
        d.appr_finished_time,
        d.credit_status,
        TRY_CAST(
            TRIM(CAST(d.loan_amount AS STRING)) AS DECIMAL(18, 2)
        ) AS loan_amount
    FROM ods_product_stg2.jet_lps_lps_flow_drawdown d
    INNER JOIN base_users b
        ON d.user_no = b.user_no
       AND d.created_time >= b.reg_time
    WHERE d.del_flag = 0
),
draw_one AS (
    SELECT
        user_no,
        COUNT(*) AS draw_record_count,
        SUM(CASE WHEN contact_sign_time IS NOT NULL THEN 1 ELSE 0 END)
            AS signed_draw_count,
        SUM(CASE
            WHEN contact_sign_time IS NOT NULL THEN COALESCE(loan_amount, 0)
            ELSE 0
        END) AS signed_loan_amount,
        MAX(created_time) AS loan_risk_time,
        MAX(contact_sign_time) AS loan_sign_time
    FROM draw_rows
    GROUP BY user_no
),
latest_draw_one AS (
    SELECT user_no, appr_finished_time, credit_status
    FROM (
        SELECT
            user_no,
            appr_finished_time,
            credit_status,
            ROW_NUMBER() OVER (
                PARTITION BY user_no
                ORDER BY created_time DESC, updated_time DESC
            ) AS rn
        FROM draw_rows
    ) t
    WHERE rn = 1
),
first_signed_ranked AS (
    SELECT
        user_no,
        loan_amount,
        ROW_NUMBER() OVER (
            PARTITION BY user_no
            ORDER BY contact_sign_time ASC
        ) AS rn
    FROM draw_rows
    WHERE contact_sign_time IS NOT NULL
),
first_signed_one AS (
    SELECT user_no, loan_amount AS first_sign_amount
    FROM first_signed_ranked
    WHERE rn = 1
),

risk_one AS (
    SELECT userno, custGroup_new, risk_score, scoreBackup
    FROM (
        SELECT
            r.userno,
            r.custGroup_new,
            r.risk_score,
            r.scoreBackup,
            ROW_NUMBER() OVER (
                PARTITION BY r.userno
                ORDER BY r.date_appl1 DESC
            ) AS rn
        FROM dw_risk.riskpolicy_onboarding_base_yhl r
        INNER JOIN base_users b
            ON r.userno = b.user_no
           AND r.date_appl1 >= b.reg_time
    ) t
    WHERE rn = 1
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
    SELECT user_no, auth_result
    FROM (
        SELECT
            i.user_no,
            i.auth_result,
            ROW_NUMBER() OVER (
                PARTITION BY i.user_no
                ORDER BY COALESCE(i.updated_time, i.created_time) DESC, i.id DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_user_income i
        INNER JOIN base_users b
            ON i.user_no = b.user_no
           AND i.created_time >= b.reg_time
    ) t
    WHERE rn = 1
),

ob_one AS (
    SELECT
        user_no,
        'Y' AS ob_start,
        CASE WHEN flow_status = 'COMPLETED' THEN 'Y' ELSE 'N' END AS ob_submit,
        CASE WHEN flow_result = 'SUCCESS' THEN 'Y' ELSE 'N' END AS ob_pass
    FROM (
        SELECT
            o.user_no,
            o.flow_status,
            o.flow_result,
            ROW_NUMBER() OVER (
                PARTITION BY o.user_no
                ORDER BY COALESCE(o.updated_time, o.created_time) DESC, o.id DESC
            ) AS rn
        FROM ods_product_stg2.jet_lps_lps_ob_main o
        INNER JOIN base_users b
            ON o.user_no = b.user_no
           AND o.created_time >= b.reg_time
        WHERE o.del_flag = 0
    ) t
    WHERE rn = 1
),

outbound_users AS (
    SELECT o.user_no
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN base_users b
        ON o.user_no = b.user_no
    GROUP BY o.user_no
),

outbound_latest_callback_time AS (
    SELECT
        o.user_no,
        MAX(o.callback_time) AS latest_callback_time
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN base_users b
        ON o.user_no = b.user_no
    WHERE o.callback_time IS NOT NULL
    GROUP BY o.user_no
),

outbound_latest_callback_sort_time AS (
    SELECT
        o.user_no,
        t.latest_callback_time,
        MAX(COALESCE(o.updated_time, o.created_time)) AS latest_sort_time
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN outbound_latest_callback_time t
        ON o.user_no = t.user_no
       AND o.callback_time = t.latest_callback_time
    GROUP BY o.user_no, t.latest_callback_time
),

outbound_latest_callback_id AS (
    SELECT
        o.user_no,
        MAX(o.id) AS latest_id
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN outbound_latest_callback_sort_time t
        ON o.user_no = t.user_no
       AND o.callback_time = t.latest_callback_time
       AND COALESCE(o.updated_time, o.created_time) = t.latest_sort_time
    GROUP BY o.user_no
),

outbound_latest_callback AS (
    SELECT
        o.user_no,
        o.callback_time,
        o.call_state
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN outbound_latest_callback_id i
        ON o.user_no = i.user_no
       AND o.id = i.latest_id
),

outbound_call_one AS (
    SELECT
        u.user_no,
        l.callback_time AS latest_callback_time,
        l.call_state
    FROM outbound_users u
    LEFT JOIN outbound_latest_callback l
        ON u.user_no = l.user_no
),

app_event_one AS (
    SELECT
        user_no,
        MAX(event_time) AS app_open_time_latest,
        SUM(CASE
            WHEN is_app_event = 1
             AND event_time >= DATE_SUB(NOW(), INTERVAL 7 DAY) THEN 1 ELSE 0
        END) AS app_open_cnt_7d,
        SUM(CASE
            WHEN is_app_event = 1
             AND event_time >= DATE_SUB(NOW(), INTERVAL 15 DAY) THEN 1 ELSE 0
        END) AS app_open_cnt_15d
    FROM (
        SELECT
            e.user_no,
            CAST(
                FROM_UNIXTIME(
                    TRY_CAST(
                        TRIM(CAST(e.event_timestamp AS STRING)) AS BIGINT
                    ) / 1000
                ) AS DATETIME
            ) AS event_time,
            CASE
                WHEN e.report_event_name LIKE '%A_app_launch%'
                  OR e.report_event_name LIKE '%A_app_foreground%'
                THEN 1 ELSE 0
            END AS is_app_event
        FROM ods_product_stg2.jet_lps_lps_report_event e
        INNER JOIN base_users b
            ON e.user_no = b.user_no
        WHERE (
                e.report_event_name LIKE '%h5_app_launch%'
             OR e.report_event_name LIKE '%h5_app_foreground%'
             OR e.report_event_name LIKE '%A_app_launch%'
             OR e.report_event_name LIKE '%A_app_foreground%'
        )
          AND e.created_time >= b.reg_time
          AND TRIM(CAST(e.event_timestamp AS STRING)) REGEXP '^[0-9]{13}$'
    ) t
    GROUP BY user_no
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
                WHEN ue.gross_annual_income IS NOT NULL
                 AND TRIM(CAST(ue.job_position AS STRING)) IN ('5003', '5004', '5005', '5009')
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
        WHEN ic.has_iban_time = 1 THEN 'Y'
        WHEN isc.user_no IS NOT NULL THEN 'N'
        ELSE NULL
    END, '') AS is_iban_comp,
    COALESCE(b.red_flag, '') AS red_flag,
    COALESCE(cr.credit_status, '') AS credit_status,
    TRY_CAST(fp.apply_amount AS INT) AS apply_amount,
    TRY_CAST(crl.credit_line AS INT) AS credit_line,
    TRY_CAST(crc.credit_confirm_amount AS INT) AS credit_confirm_amount,
    TRY_CAST(cl.available_amount AS INT) AS available_amount,
    TRY_CAST(cl.frozen_amount AS INT) AS frozen_amount,
    FLOOR(
        COALESCE(dr.signed_loan_amount, 0)
        / NULLIF(crc.credit_confirm_amount, 0) * 100
    ) AS credit_utilization_rate,
    COALESCE(CASE
        WHEN crl.credit_line > fp.apply_amount THEN 'I'
        WHEN crl.credit_line = fp.apply_amount THEN 'E'
        WHEN crl.credit_line < fp.apply_amount THEN 'D'
        ELSE NULL
    END, '') AS credit_apply_cmp,
    COALESCE(CASE
        WHEN cr.credit_status = 'A'
         AND crc.credit_confirm_amount IS NULL THEN 'Unconfirm'
        WHEN crc.credit_confirm_amount = crl.credit_line THEN 'EQ'
        WHEN crc.credit_confirm_amount < crl.credit_line THEN 'LE'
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
         AND lrs.loan_start_time IS NULL
        THEN IF(
            GREATEST(TIMESTAMPDIFF(MINUTE, cr.credit_pass_time, NOW()), 0) > 43200,
            43210,
            GREATEST(TIMESTAMPDIFF(MINUTE, cr.credit_pass_time, NOW()), 0)
        )
        ELSE NULL
    END AS credit_to_loanstart_minutes,
    CASE
        WHEN cr.credit_pass_time IS NOT NULL
         AND lrs.loan_start_time IS NULL
        THEN GREATEST(
            FLOOR(TIMESTAMPDIFF(SECOND, cr.credit_pass_time, NOW()) / 86400),
            0
        )
        ELSE NULL
    END AS credit_to_loanstart_day,
    CASE
        WHEN crc.credit_confirm_time IS NOT NULL
         AND lrs.loan_start_time IS NULL
        THEN TRY_CAST(
            GREATEST(
                FLOOR(TIMESTAMPDIFF(SECOND, crc.credit_confirm_time, NOW()) / 60),
                0
            ) AS BIGINT
        )
        ELSE NULL
    END AS confirm_to_loan_start_minutes,
    CASE
        WHEN crc.credit_confirm_time IS NOT NULL
         AND lrs.loan_start_time IS NULL
        THEN TRY_CAST(
            GREATEST(
                FLOOR(TIMESTAMPDIFF(SECOND, crc.credit_confirm_time, NOW()) / 86400),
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
    TRY_CAST(fs.first_sign_amount AS INT) AS first_sign_amount,
    COALESCE(lc.loan_sign_num, 0) AS loan_sign_num,
    COALESCE(ae.app_open_time_latest, cur.app_open_time_latest) AS app_open_time_latest,
    lrs.loan_start_time,
    dr.loan_risk_time,
    ld.appr_finished_time AS loan_risk_appr_time,
    COALESCE(ld.credit_status, '') AS loan_risk_appr_result,
    dr.loan_sign_time,
    COALESCE(CASE
        WHEN lrf.user_no IS NOT NULL AND iv.need_income = 'Y' THEN 'Y'
        WHEN lrf.user_no IS NOT NULL AND iv.need_income = 'N' THEN 'N'
        WHEN lrf.user_no IS NOT NULL AND iv.user_no IS NULL THEN 'N'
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
    COALESCE(ml.model_ato_loanamt_all_level, '') AS model_ato_loanamt_all_level,
    COALESCE(ml.model_ato_loanamt_google_level, '') AS model_ato_loanamt_google_level,
    COALESCE(ml.model_ato_loanamt_meta_level, '') AS model_ato_loanamt_meta_level,
    COALESCE(ml.score_credit_apply_all_level, '') AS score_credit_apply_all_level,
    COALESCE(ml.score_credit_apply_google_level, '') AS score_credit_apply_google_level,
    COALESCE(ml.score_credit_apply_meta_level, '') AS score_credit_apply_meta_level,
    CASE
        WHEN os.supplement_status = 'SUCCESS' THEN 'Completed'
        WHEN os.supplement_status = 'TIMEOUT' THEN 'Expired, not processed'
        WHEN os.supplement_status = 'WAITING'
         AND os.credit_status = 'S'
         AND NOW() >= os.start_time
         AND NOW() < os.expire_time THEN 'Not completed'
        ELSE ''
    END AS ob_supplement_status,
    CASE
        WHEN os.supplement_status = 'WAITING'
         AND os.credit_status = 'S'
         AND NOW() >= os.start_time
         AND NOW() < os.expire_time
         AND DATEDIFF(CURDATE(), DATE(os.start_time)) BETWEEN 0 AND 7
        THEN CONCAT('T', CAST(DATEDIFF(CURDATE(), DATE(os.start_time)) AS STRING))
        ELSE ''
    END AS ob_supplement_day,
    os.start_time AS ob_supplement_start_time
FROM base_users b
LEFT JOIN dw_product_stg2.dws_product_user_tag_wide cur
    ON b.user_no = cur.user_no
LEFT JOIN user_ext_one ue
    ON b.user_no = ue.user_no
LEFT JOIN reg_attr_one ra
    ON b.user_no = ra.user_no
LEFT JOIN comp_attr_one ca
    ON b.user_no = ca.user_no
LEFT JOIN flow_pre_one fp
    ON b.user_no = fp.user_no
LEFT JOIN loan_start_one lrs
    ON b.user_no = lrs.user_no
LEFT JOIN lr_flow_users lrf
    ON b.user_no = lrf.user_no
LEFT JOIN referrer_group_one rg
    ON b.user_no = rg.user_no
LEFT JOIN iban_completion ic
    ON b.user_no = ic.user_no
LEFT JOIN phone_one ph
    ON b.user_no = ph.user_no
LEFT JOIN credit_one cr
    ON b.user_no = cr.user_no
LEFT JOIN credit_line_one crl
    ON b.user_no = crl.user_no
LEFT JOIN credit_confirm_one crc
    ON b.user_no = crc.user_no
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
LEFT JOIN latest_draw_one ld
    ON b.user_no = ld.user_no
LEFT JOIN first_signed_one fs
    ON b.user_no = fs.user_no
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
    ON b.user_no = ml.user_no;




