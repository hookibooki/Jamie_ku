-- ==============================================================================
-- 首次生成昨日快照：写入 ADS/USER 双行。
-- 注意：本脚本只应走海豚条件分支的默认路径（昨日 USER 行不存在时执行）。
-- 海豚配置：SQL类型选择“查询”；DELETE 请放在前置SQL中，使用 pre_delete_batch.sql。
-- 每批保留 stat_date ∈ [batch_date - 30, batch_date]，即 D+0 ~ D+30。
INSERT INTO dws_market_meta_ad_user_day
(
    batch_date,
    cohort_age,
    stat_date,
    row_type,
    ad_id,
    ad_name,
    asset_id,
    account_id,
    account_name,
    campaign_id,
    campaign_name,
    cost_eur,
    ad_click_count,
    app_activate_cnt,
    reg_cnt,
    credit_complete_user_cnt,
    red_hit_user_cnt,
    credit_pass_user_cnt,
    draw_start_user_cnt,
    draw_done_user_cnt,
    draw_pass_user_cnt,
    credit_line_sum,
    total_loan_amt,
    credit_loan_amt,
    sum_loan_sign_amt,
    rating_a_user_cnt,
    rating_b_user_cnt,
    rating_c_user_cnt,
    rating_d_user_cnt,
    score_700_cnt,
    score_640_700_cnt,
    material_type,
    bid_type,
    impressions
)
WITH
campaign_name_latest AS (
    SELECT campaign_id, campaign_name
    FROM (
        SELECT
            campaign_id,
            campaign_name,
            ROW_NUMBER() OVER (
                PARTITION BY campaign_id
                ORDER BY report_date DESC, campaign_name DESC
            ) AS rn
        FROM ods_market.jet_mos_mos_media_ad_report_daily
        WHERE media_code = 'meta'
          AND campaign_id IS NOT NULL
          AND campaign_id <> ''
          AND campaign_name IS NOT NULL
          AND campaign_name <> ''
    ) x
    WHERE rn = 1
),
c_single AS (
    SELECT
        ad_id,
        GROUP_CONCAT(DISTINCT asset_id ORDER BY asset_id SEPARATOR ';') AS asset_id
    FROM ods_market.jet_mos_mos_media_creative_asset
    WHERE media_code = 'meta'
    GROUP BY ad_id
),
m_1 AS (
    SELECT
        a.ad_id,
        IFNULL(a.ad_name, '') AS ad_name,
        a.report_date AS stat_date,
        a.account_id,
        a.account_name,
        a.campaign_id,
        MAX(COALESCE(cn.campaign_name, a.campaign_name)) AS campaign_name,
        SUM(a.clicks) AS ad_click_count,
        SUM(a.impressions) AS impressions,
        ROUND(IFNULL(SUM(a.spend_micros), 0) / 1000000.0, 2) AS cost_eur,
        SUM(CASE WHEN a.actions LIKE '%omni_activate_app%' THEN 1 ELSE 0 END) AS app_activate_cnt
    FROM ods_market.jet_mos_mos_media_ad_report_daily a
    LEFT JOIN campaign_name_latest cn
        ON cn.campaign_id = a.campaign_id
    WHERE a.media_code = 'meta'
      AND a.report_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND a.report_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
    GROUP BY a.ad_id, a.ad_name, a.report_date, a.account_id, a.account_name, a.campaign_id
),
r_1 AS (
    SELECT
        w.user_no,
        w.reg_date,
        CASE WHEN w.utm_content REGEXP '^[0-9]+$' THEN w.utm_content END AS ad_id_match
    FROM dw_product.dm_user_growth_wide w
    WHERE w.user_no IS NOT NULL
      AND w.reg_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND w.reg_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
      AND LOWER(COALESCE(w.utm_source, '')) REGEXP 'face|fb|insta'
      AND w.organic_flag IS NOT NULL
      AND w.organic_flag <> 1
),
user_distinct_base AS (
    SELECT DISTINCT
        r.ad_id_match,
        r.reg_date,
        r.user_no,
        w.is_credit,
        w.is_loan,
        w.credit_approve_count,
        w.credit_compelete_count,
        w.loan_start_count,
        w.loan_compelete_count,
        w.loan_sign_count,
        w.loan_approve_count,
        w.loan_apply_amt,
        w.loan_approve_amt,
        COALESCE(w.credit_line, 0) AS credit_line,
        COALESCE(w.loan_amt, 0) AS loan_amt,
        CASE WHEN w.red_flag = 'KO' THEN 1 ELSE 0 END AS is_blacklist,
        w.cust_group_new,
        w.credit_score
    FROM r_1 r
    LEFT JOIN dw_product.dm_user_growth_wide w
        ON w.user_no = r.user_no
    WHERE r.ad_id_match IS NOT NULL
),
user_agg AS (
    SELECT
        base.ad_id_match,
        base.reg_date,
        COUNT(DISTINCT base.user_no) AS reg_cnt,
        SUM(
            CASE WHEN base.credit_compelete_count > 0
                 THEN 1 ELSE 0
            END
        ) AS credit_complete_user_cnt,
        SUM(CASE WHEN base.is_blacklist = 1 THEN 1 ELSE 0 END) AS red_hit_user_cnt,
        SUM(base.is_credit) AS credit_pass_user_cnt,
        SUM(base.loan_start_count) AS draw_start_user_cnt,
        SUM(base.loan_compelete_count) AS draw_done_user_cnt,
        SUM(base.loan_approve_count) AS draw_pass_user_cnt,
        SUM(base.credit_line) AS credit_line_sum,
        SUM(base.loan_amt) AS total_loan_amt,
        SUM(CASE WHEN base.is_loan > 0 THEN base.credit_line ELSE 0 END) AS credit_loan_amt,
        SUM(IF(base.loan_sign_count>0,base.loan_approve_amt,0)) AS sum_loan_sign_amt,
        SUM(CASE WHEN LEFT(UPPER(COALESCE(base.cust_group_new, '')) ,1) = 'A' THEN 1 ELSE 0 END) AS rating_a_user_cnt,
        SUM(CASE WHEN LEFT(UPPER(COALESCE(base.cust_group_new, '')) ,1) = 'B' THEN 1 ELSE 0 END) AS rating_b_user_cnt,
        SUM(CASE WHEN LEFT(UPPER(COALESCE(base.cust_group_new, '')) ,1) = 'C' THEN 1 ELSE 0 END) AS rating_c_user_cnt,
        SUM(CASE WHEN LEFT(UPPER(COALESCE(base.cust_group_new, '')) ,1) = 'D' THEN 1 ELSE 0 END) AS rating_d_user_cnt,
        SUM(CASE WHEN base.is_credit = 1 AND base.credit_score >= 700 THEN 1 ELSE 0 END) AS score_700_cnt,
        SUM(CASE WHEN base.is_credit = 1 AND base.credit_score >= 640 AND base.credit_score < 700 THEN 1 ELSE 0 END) AS score_640_700_cnt
    FROM user_distinct_base base
    GROUP BY base.ad_id_match, base.reg_date
),
full_join_data AS (
    SELECT
        m.stat_date,
        m.ad_id,
        m.ad_name,
        IFNULL((SELECT asset_id FROM c_single s WHERE s.ad_id = m.ad_id LIMIT 1), '') AS asset_id,
        m.account_id,
        m.account_name,
        m.campaign_id,
        m.campaign_name,
        m.cost_eur,
        m.ad_click_count,
        m.app_activate_cnt,
        IFNULL(ua.reg_cnt, 0) AS reg_cnt,
        IFNULL(ua.credit_complete_user_cnt, 0) AS credit_complete_user_cnt,
        IFNULL(ua.red_hit_user_cnt, 0) AS red_hit_user_cnt,
        IFNULL(ua.credit_pass_user_cnt, 0) AS credit_pass_user_cnt,
        IFNULL(ua.draw_start_user_cnt, 0) AS draw_start_user_cnt,
        IFNULL(ua.draw_done_user_cnt, 0) AS draw_done_user_cnt,
        IFNULL(ua.draw_pass_user_cnt, 0) AS draw_pass_user_cnt,
        IFNULL(ua.credit_line_sum, 0) AS credit_line_sum,
        IFNULL(ua.total_loan_amt, 0) AS total_loan_amt,
        IFNULL(ua.credit_loan_amt, 0) AS credit_loan_amt,
        IFNULL(ua.sum_loan_sign_amt, 0) AS sum_loan_sign_amt,
        IFNULL(ua.rating_a_user_cnt, 0) AS rating_a_user_cnt,
        IFNULL(ua.rating_b_user_cnt, 0) AS rating_b_user_cnt,
        IFNULL(ua.rating_c_user_cnt, 0) AS rating_c_user_cnt,
        IFNULL(ua.rating_d_user_cnt, 0) AS rating_d_user_cnt,
        IFNULL(ua.score_700_cnt, 0) AS score_700_cnt,
        IFNULL(ua.score_640_700_cnt, 0) AS score_640_700_cnt,
        m.impressions
    FROM m_1 m
    LEFT JOIN user_agg ua
        ON CAST(m.ad_id AS STRING) = ua.ad_id_match
        AND m.stat_date = ua.reg_date
)
SELECT
    DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY) AS batch_date,
    DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), fd.stat_date) AS cohort_age,
    fd.stat_date,
    'ADS' AS row_type,
    fd.ad_id,
    fd.ad_name,
    fd.asset_id,
    fd.account_id,
    fd.account_name,
    fd.campaign_id,
    fd.campaign_name,
    fd.cost_eur,
    fd.ad_click_count,
    fd.app_activate_cnt,
    0 AS reg_cnt,
    0 AS credit_complete_user_cnt,
    0 AS red_hit_user_cnt,
    0 AS credit_pass_user_cnt,
    0 AS draw_start_user_cnt,
    0 AS draw_done_user_cnt,
    0 AS draw_pass_user_cnt,
    0 AS credit_line_sum,
    0 AS total_loan_amt,
    0 AS credit_loan_amt,
    0 AS sum_loan_sign_amt,
    0 AS rating_a_user_cnt,
    0 AS rating_b_user_cnt,
    0 AS rating_c_user_cnt,
    0 AS rating_d_user_cnt,
    0 AS score_700_cnt,
    0 AS score_640_700_cnt,
    CASE
        WHEN fd.ad_name = '' THEN 'PICTURE'
        WHEN LEFT(fd.ad_name, 1) = 'V' THEN 'VIDEO'
        WHEN LOCATE('_', fd.ad_name) > 0 AND UPPER(SUBSTRING(fd.ad_name, LOCATE('_', fd.ad_name)+1, 1)) = 'V' THEN 'VIDEO'
        WHEN LOCATE('LYY', fd.ad_name) > 0 THEN 'VIDEO'
        ELSE 'PICTURE'
    END AS material_type,
    CASE
        WHEN fd.campaign_name LIKE '%CC%' THEN 'CC'
        WHEN fd.campaign_name LIKE '%LC%' THEN 'LC'
    END AS bid_type,
    fd.impressions
FROM full_join_data fd
WHERE fd.stat_date IS NOT NULL
  AND DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), fd.stat_date) BETWEEN 0 AND 30

UNION ALL

SELECT
    DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY) AS batch_date,
    DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), fd.stat_date) AS cohort_age,
    fd.stat_date,
    'USER' AS row_type,
    fd.ad_id,
    fd.ad_name,
    fd.asset_id,
    fd.account_id,
    fd.account_name,
    fd.campaign_id,
    fd.campaign_name,
    0 AS cost_eur,
    0 AS ad_click_count,
    0 AS app_activate_cnt,
    fd.reg_cnt,
    fd.credit_complete_user_cnt,
    fd.red_hit_user_cnt,
    fd.credit_pass_user_cnt,
    fd.draw_start_user_cnt,
    fd.draw_done_user_cnt,
    fd.draw_pass_user_cnt,
    fd.credit_line_sum,
    fd.total_loan_amt,
    fd.credit_loan_amt,
    fd.sum_loan_sign_amt,
    fd.rating_a_user_cnt,
    fd.rating_b_user_cnt,
    fd.rating_c_user_cnt,
    fd.rating_d_user_cnt,
    fd.score_700_cnt,
    fd.score_640_700_cnt,
    CASE
        WHEN fd.ad_name = '' THEN 'PICTURE'
        WHEN LEFT(fd.ad_name, 1) = 'V' THEN 'VIDEO'
        WHEN LOCATE('_', fd.ad_name) > 0 AND UPPER(SUBSTRING(fd.ad_name, LOCATE('_', fd.ad_name)+1, 1)) = 'V' THEN 'VIDEO'
        WHEN LOCATE('LYY', fd.ad_name) > 0 THEN 'VIDEO'
        ELSE 'PICTURE'
    END AS material_type,
    CASE
        WHEN fd.campaign_name LIKE '%CC%' THEN 'CC'
        WHEN fd.campaign_name LIKE '%LC%' THEN 'LC'
    END AS bid_type,
    0 AS impressions
FROM full_join_data fd
WHERE fd.stat_date IS NOT NULL
  AND DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), fd.stat_date) BETWEEN 0 AND 30;


-- ==============================================================================
