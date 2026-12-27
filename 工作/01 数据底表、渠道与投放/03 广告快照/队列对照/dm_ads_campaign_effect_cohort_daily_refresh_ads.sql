-- =============================================================================
-- dw_product.dm_ads_campaign_effect_cohort_daily —— 仅刷新「广告指标行(ad行)」
--
-- 背景：
--   主 cohort 任务(dm_ads_campaign_effect_cohort_daily.sql)凌晨 05:30 跑，
--   T-1(=昨日)的 Google / Meta / MOS 展点消可能还没完全同步进
--   dw_product.dm_ads_campaign_daily，导致当时算出的 ad行 impressions / clicks /
--   cost / first_open 偏少或为 NULL，或者某些 T-1 新建计划还没出现在维表里。
--
-- 本脚本：
--   · 只 DELETE + INSERT 那些 ad行：
--         client_type = 'ALL' AND cust_group = 'ALL' AND credit_score_bucket = 'ALL'
--   · 目标 batch_date = 昨日(CURRENT_DATE() - 1)，与主任务保持一致
--   · 用户行(reg_num / loan_num 等)完全不碰，避免误伤
--   · 幂等，同一天可重复执行
--
-- 调度建议：
--   主任务 05:30 之后，在上游 dm_ads_campaign_daily 再次刷新完成后触发一次，
--   例如每日 10:00 / 14:00 跑一次，cron: 0 0 10,14 * * ?
--   也可以接到 dm_ads_campaign_daily 的下游 dependency，它跑完就触发。
--
-- 限制：
--   用户行(cust_group != 'ALL')的 media_code / campaign_name / c_client_type
--   字段不在本脚本刷新范围内。这些字段依赖 campaign 维度分组，若要修正请
--   重跑主 cohort 任务。
-- =============================================================================

-- 1) 幂等：清理当前 batch_date 的 ad行
DELETE FROM dw_product.dm_ads_campaign_effect_cohort_daily
WHERE batch_date          = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
  AND client_type         = 'ALL'
  AND cust_group          = 'ALL'
  AND credit_score_bucket = 'ALL';


-- 2) 重新插入 ad行 (仅主脚本的第一个 UNION 分支)
INSERT INTO dw_product.dm_ads_campaign_effect_cohort_daily
(
  batch_date, cohort_age,
  stat_date, reg_week, media_code, campaign_id, campaign_name,
  ad_group_id, ad_group_name, ad_id, ad_name,
  client_type, c_client_type, cust_group, credit_score_bucket,
  cust_group_new, scr_bkup_grp,
  impressions, clicks, cost, t_cost, first_open,
  reg_num, red_num, login_num, credit_num, loan_num,
  credit_compelete_num, credit_line, credit_confirm_amt,
  loan_comp_num, loan_start_num, loan_appr_num, loan_appr_amt, loan_sign_num, loan_amt,
  loan_credit_amt, loan_credit_confirm_amt, loan_term_avg,
  etl_time
)
/* campaign 改名后，若各分支各自取名（MAX 取字典序最大），同一 campaign_id 会带着新旧两个名字
   写进结果表，报表上拆成两行。这里按 campaign_id 统一取最近跑批日的名称。 */
WITH campaign_name_latest AS (
    SELECT campaign_id, campaign_name
    FROM (
        SELECT
            campaign_id,
            campaign_name,
            ROW_NUMBER() OVER (
                PARTITION BY campaign_id
                ORDER BY stat_date DESC, campaign_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE campaign_id   IS NOT NULL AND campaign_id   <> ''
          AND campaign_name IS NOT NULL AND campaign_name <> ''
    ) x
    WHERE rn = 1
),

/* 广告维表：ad_id -> 最近一次跑批日的名称，避免广告改名把一个 ad_id 拆成两行。
   与主 cohort 脚本保持同一套口径。 */
ad_dim_latest AS (
    SELECT ad_id, ad_group_name, ad_name
    FROM (
        SELECT
            ad_id, ad_group_name, ad_name,
            ROW_NUMBER() OVER (
                PARTITION BY ad_id
                ORDER BY stat_date DESC, ad_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE media_code = 'Facebook Ads'
          AND COALESCE(ad_id, '') <> ''
    ) x
    WHERE rn = 1
)
SELECT
    DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)                             AS batch_date,
    DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), t.stat_date)      AS cohort_age,

    t.stat_date,
    t.reg_week,
    t.media_code,
    t.campaign_id,
    t.campaign_name,
    t.ad_group_id,
    t.ad_group_name,
    t.ad_id,
    t.ad_name,

    t.client_type,
    t.c_client_type,
    t.cust_group,
    t.credit_score_bucket,
    t.cust_group_new,
    t.scr_bkup_grp,

    t.impressions,
    t.clicks,
    t.cost,
    t.t_cost,
    t.first_open,

    0 AS reg_num,
    0 AS red_num,
    0 AS login_num,
    0 AS credit_num,
    0 AS loan_num,
    0 AS credit_compelete_num,
    0 AS credit_line,
    0 AS credit_confirm_amt,
    0 AS loan_comp_num,
    0 AS loan_start_num,
    0 AS loan_appr_num,
    0 AS loan_appr_amt,
    0 AS loan_sign_num,
    0 AS loan_amt,
    0 AS loan_credit_amt,
    0 AS loan_credit_confirm_amt,
    0 AS loan_term_avg,

    NOW() AS etl_time
FROM (
    /* ================= 付费渠道 - 广告指标行 =================
       client_type / cust_group / credit_score_bucket = 'ALL'
       与主 cohort 脚本完全一致，只保留这一段。
    */
    SELECT
        a.stat_date,
        a.reg_week,
        a.media_code,
        a.campaign_id,
        /* 取最新名称；外层 MAX 只是为了满足聚合语法，cn 每个 campaign_id 只有一行，结果唯一 */
        MAX(COALESCE(cn.campaign_name, a.campaign_name)) AS campaign_name,

        /* 广告维度直接透传上游。非 Meta 渠道上游即为空串，无需特殊处理。 */
        COALESCE(a.ad_group_id, '')                      AS ad_group_id,
        MAX(COALESCE(ad.ad_group_name, a.ad_group_name, '')) AS ad_group_name,
        COALESCE(a.ad_id, '')                            AS ad_id,
        MAX(COALESCE(ad.ad_name, a.ad_name, ''))         AS ad_name,

        'ALL'                               AS client_type,
        COALESCE(a.client_type, 'Unknown')  AS c_client_type,
        'ALL'                               AS cust_group,
        'ALL'                               AS credit_score_bucket,
        'ALL'                               AS cust_group_new,
        'ALL'                               AS scr_bkup_grp,

        SUM(a.impressions)    AS impressions,
        SUM(a.clicks)         AS clicks,
        ROUND(SUM(a.cost), 2) AS cost,
        ROUND(SUM(a.t_cost), 2) AS t_cost,
        SUM(a.first_open)     AS first_open
    FROM dw_product.dm_ads_campaign_daily a
    LEFT JOIN campaign_name_latest cn ON cn.campaign_id = a.campaign_id
    LEFT JOIN ad_dim_latest        ad ON ad.ad_id      = a.ad_id AND COALESCE(a.ad_id, '') <> ''
    WHERE a.stat_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND a.stat_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
      AND a.media_code != 'Organic'
    GROUP BY a.stat_date, a.reg_week, a.media_code, a.campaign_id, COALESCE(a.client_type, 'Unknown'),
             COALESCE(a.ad_group_id, ''), COALESCE(a.ad_id, '')
) t
WHERE t.stat_date IS NOT NULL
  AND DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), t.stat_date) BETWEEN 0 AND 30
;
