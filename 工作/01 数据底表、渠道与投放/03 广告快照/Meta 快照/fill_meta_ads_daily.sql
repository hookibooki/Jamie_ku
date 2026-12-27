-- 同一 batch_date 重跑时仅写入 ADS 行，USER 行保持首次生成时的快照值。
-- 海豚配置：SQL类型选择“查询”；DELETE 请放在前置SQL中，使用 pre_delete_ads.sql。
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
)
SELECT
    DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY) AS batch_date,
    DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), m.stat_date) AS cohort_age,
    m.stat_date,
    'ADS' AS row_type,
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
        WHEN m.ad_name = '' THEN 'PICTURE'
        WHEN LEFT(m.ad_name, 1) = 'V' THEN 'VIDEO'
        WHEN LOCATE('_', m.ad_name) > 0 AND UPPER(SUBSTRING(m.ad_name, LOCATE('_', m.ad_name)+1, 1)) = 'V' THEN 'VIDEO'
        WHEN LOCATE('LYY', m.ad_name) > 0 THEN 'VIDEO'
        ELSE 'PICTURE'
    END AS material_type,
    CASE
        WHEN m.campaign_name LIKE '%CC%' THEN 'CC'
        WHEN m.campaign_name LIKE '%LC%' THEN 'LC'
    END AS bid_type,
    m.impressions
FROM m_1 m
WHERE m.stat_date IS NOT NULL
  AND DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), m.stat_date) BETWEEN 0 AND 30;

