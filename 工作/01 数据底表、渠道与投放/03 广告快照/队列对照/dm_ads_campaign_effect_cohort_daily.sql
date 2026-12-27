-- =============================================================================
-- dw_product.dm_ads_campaign_effect_cohort_daily
--
-- 目的：
--   在 dm_ads_campaign_effect_daily 的基础上做 cohort 快照。
--   batch_date 记录「被快照的业务日」= 前一天(yesterday = CURRENT_DATE() - 1)。
--   每天凌晨跑批一次，把过去 31 天(stat_date ∈ [batch_date-30, batch_date])
--   所有维度组合的当前累计值各留一份快照；同一 cohort(stat_date + 维度)
--   在最长 31 天生命周期里会生成 D+0 ~ D+30 共 31 行，便于：
--     · D+N 对比：     WHERE cohort_age = N
--     · D_latest：     WHERE batch_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
--                      (每天凌晨跑完，昨日 batch 即最新快照)
--     · cohort 漂移曲线：
--         SELECT cohort_age, SUM(loan_num), SUM(loan_amt)
--         FROM  dw_product.dm_ads_campaign_effect_cohort_daily
--         WHERE stat_date = '2026-04-15'
--         GROUP BY cohort_age ORDER BY cohort_age;
--
-- 调度：
--   推荐 DolphinScheduler 每日凌晨 05:30 跑一次(cron: 0 30 5 * * ?)，
--   需在 dm_ads_campaign_daily / dm_user_growth_wide 之后。
--   cohort_age=0 = 注册当天 end-of-day 状态；cohort_age=N = 注册后第 N 天末状态。
--
-- 幂等：
--   一天内可重复执行。先 DELETE 该 batch_date 再 INSERT。
--
-- 不影响原表 dw_product.dm_ads_campaign_effect_daily，继续各走各的。
-- =============================================================================

CREATE TABLE IF NOT EXISTS dw_product.dm_ads_campaign_effect_cohort_daily (

  /* 新增快照维度 */
  batch_date   DATE         COMMENT '快照业务日(= CURRENT_DATE() - 1, 凌晨跑批快照的是昨日末状态)',
  cohort_age   INT          COMMENT 'batch_date - stat_date，0..30',

  /* 时间 */
  stat_date    DATE         COMMENT '业务统计日，对用户行即 reg_date',
  reg_week     VARCHAR(20),

  /* 渠道 */
  media_code    VARCHAR(50),
  campaign_id   VARCHAR(100),
  campaign_name VARCHAR(255),

  /* 广告组 / 广告维度：仅 Meta 有值，其余渠道恒为空串 ''。
     广告行来自 dm_ads_campaign_daily；用户行来自归因 UTM（utm_group / utm_content），
     归因不上的用户落在 ad_id='' 的兜底行上，保证 SUM 到 campaign 级仍然守恒。 */
  ad_group_id   VARCHAR(100) COMMENT 'Meta adset_id；非 Meta 或未归因为空串',
  ad_group_name VARCHAR(512) COMMENT 'Meta adset_name；非 Meta 或未归因为空串',
  ad_id         VARCHAR(100) COMMENT 'Meta ad_id；非 Meta 或未归因为空串',
  ad_name       VARCHAR(512) COMMENT 'Meta ad_name；非 Meta 或未归因为空串',

  /* 用户维度（广告指标行均为 'ALL'） */
  client_type         VARCHAR(20),
  c_client_type       VARCHAR(20) COMMENT 'campaign 维度 client_type（来自 dm_ads_campaign_daily）',
  cust_group          VARCHAR(50),
  credit_score_bucket VARCHAR(20),
  cust_group_new      VARCHAR(50) COMMENT '新版客户分组（result301.custGroup_new）',
  scr_bkup_grp        VARCHAR(50) COMMENT '备用评分分组（result301.scr_bkup_grp）',

  /* 广告指标（仅 cust_group='ALL' 行有值；不随 cohort_age 漂移，每个快照都会重新取） */
  impressions  BIGINT,
  clicks       BIGINT,
  cost         DECIMAL(18,2),
  t_cost       DECIMAL(18,2) COMMENT '含税成本（来自 dm_ads_campaign_daily.t_cost）',
  first_open   BIGINT,

  /* 用户指标（仅用户维度行有值；会随 cohort_age 累加，这就是需要 cohort 快照的原因） */
  reg_num      BIGINT,
  red_num      BIGINT,
  login_num    BIGINT,
  credit_num   BIGINT,
  loan_num     BIGINT,

  credit_compelete_num BIGINT,
  credit_line          BIGINT,
  credit_confirm_amt   BIGINT,

  /* 放款相关 */
  loan_comp_num           BIGINT,
  loan_start_num          BIGINT,
  loan_appr_num           BIGINT,
  loan_appr_amt           DECIMAL(18,2) COMMENT '动支审批通过金额（来自 dm_user_growth_wide.loan_approve_amt）',
  loan_sign_num           BIGINT,
  loan_amt                DECIMAL(18,2),
  loan_credit_amt         DECIMAL(18,2),
  loan_credit_confirm_amt DECIMAL(18,2),
  loan_term_avg           DECIMAL(18,4),

  /* ETL */
  etl_time     DATETIME
)
PROPERTIES (
  "replication_num" = "1"
);

-- 存量环境补列：CREATE TABLE IF NOT EXISTS 不会为已存在表补列，故显式 ALTER。
-- 列已存在时报错，由调度 continue-on-error 吞掉（幂等）。
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN t_cost DECIMAL(18,2) AFTER cost;
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN loan_appr_amt DECIMAL(18,2) AFTER loan_appr_num;
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN ad_group_id   VARCHAR(100) AFTER campaign_name;
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN ad_group_name VARCHAR(512) AFTER ad_group_id;
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN ad_id         VARCHAR(100) AFTER ad_group_name;
ALTER TABLE dw_product.dm_ads_campaign_effect_cohort_daily ADD COLUMN ad_name       VARCHAR(512) AFTER ad_id;


-- 幂等：一天内多次重跑，先清本次 batch(= 昨日) 再写入
DELETE FROM dw_product.dm_ads_campaign_effect_cohort_daily
WHERE batch_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY);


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
   写进结果表，报表上拆成两行。这里按 campaign_id 统一取最近跑批日的名称，广告行与用户行共用。 */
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

/* 广告维表：ad_id -> 最近一次跑批日的 ad_group_id / 名称。
   理由同 campaign_name_latest——广告改名后同一个 ad_id 会带着新旧两个名字进结果表。
   一条广告只归属一个广告组，所以按 ad_id 分区取最新行，ad_group_id 也随之唯一。 */
ad_dim_latest AS (
    SELECT ad_id, ad_group_id, ad_group_name, ad_name
    FROM (
        SELECT
            ad_id, ad_group_id, ad_group_name, ad_name,
            ROW_NUMBER() OVER (
                PARTITION BY ad_id
                ORDER BY stat_date DESC, ad_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE media_code = 'Facebook Ads'
          AND COALESCE(ad_id, '') <> ''
    ) x
    WHERE rn = 1
),

/* 广告组维表：给「只归因到广告组、没归因到具体广告」的用户补名称。 */
ad_group_dim_latest AS (
    SELECT ad_group_id, ad_group_name
    FROM (
        SELECT
            ad_group_id, ad_group_name,
            ROW_NUMBER() OVER (
                PARTITION BY ad_group_id
                ORDER BY stat_date DESC, ad_group_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE media_code = 'Facebook Ads'
          AND COALESCE(ad_group_id, '') <> ''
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

    t.reg_num,
    t.red_num,
    t.login_num,
    t.credit_num,
    t.loan_num,

    t.credit_compelete_num,
    t.credit_line,
    t.credit_confirm_amt,

    t.loan_comp_num,
    t.loan_start_num,
    t.loan_appr_num,
    t.loan_appr_amt,
    t.loan_sign_num,
    t.loan_amt,
    t.loan_credit_amt,
    t.loan_credit_confirm_amt,
    t.loan_term_avg,

    t.etl_time
FROM (

    /* ================= 付费渠道 - 广告指标行 =================
       client_type / cust_group / credit_score_bucket = 'ALL'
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

        'ALL'            AS client_type,
        COALESCE(a.client_type, 'Unknown') AS c_client_type,
        'ALL'            AS cust_group,
        'ALL'            AS credit_score_bucket,
        'ALL'            AS cust_group_new,
        'ALL'            AS scr_bkup_grp,

        SUM(a.impressions)   AS impressions,
        SUM(a.clicks)        AS clicks,
        ROUND(SUM(a.cost), 2) AS cost,
        ROUND(SUM(a.t_cost), 2) AS t_cost,
        SUM(a.first_open) AS first_open,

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

    FROM dw_product.dm_ads_campaign_daily a
    LEFT JOIN campaign_name_latest cn ON cn.campaign_id = a.campaign_id
    LEFT JOIN ad_dim_latest        ad ON ad.ad_id      = a.ad_id AND COALESCE(a.ad_id, '') <> ''
    WHERE a.stat_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND a.stat_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
      AND a.media_code != 'Organic'
    GROUP BY a.stat_date, a.reg_week, a.media_code, a.campaign_id, COALESCE(a.client_type, 'Unknown'),
             COALESCE(a.ad_group_id, ''), COALESCE(a.ad_id, '')

    UNION ALL

    /* ================= 付费渠道 - 用户指标行 =================
       以用户表为驱动，LEFT JOIN campaign 维表获取 media_code / campaign_name
       cohort 漂移由这一段体现：reg_date 同一，但今天跑和明天跑拿到的
       login / credit / loan 等累计值会不同。
    */
    SELECT
        u.reg_date       AS stat_date,
        u.reg_week,
        COALESCE(c.media_code, 'Unknown')    AS media_code,
        u.utm_campaign   AS campaign_id,
        COALESCE(cn.campaign_name, u.utm_campaign) AS campaign_name,

        /* ---- 广告归因：用户侧没有 ad_id 列，靠 UTM 约定还原 ----
           utm_content = 广告ID、utm_group = 广告组ID。两个限制条件缺一不可：
             1) 必须是 Meta。Google PMax 会把 assetgroupid 写进 utm_group 并同步到
                utm_content，同样是纯数字，不限渠道会把 Google 的资产组当成 Meta 广告。
             2) 必须是纯数字。该字段历史上混入过 JSON 等脏值。
           两条不满足就落空串兜底行，转化数不会丢，只是不细分到广告。

           CAST 到 VARCHAR(100)：utm_content 在宽表里是 varchar(4096)（当年为容纳 JSON
           脏值放宽的），直接进 GROUP BY 会按最大长度分配哈希内存，收窄到目标列宽。 */
        CAST(COALESCE(
            NULLIF(uad.ad_group_id, ''),
            CASE WHEN c.media_code = 'Facebook Ads' AND u.utm_group REGEXP '^[0-9]+$'
                 THEN u.utm_group END,
            ''
        ) AS VARCHAR(100))                   AS ad_group_id,
        COALESCE(uad.ad_group_name, agd.ad_group_name, '') AS ad_group_name,
        CAST(CASE WHEN c.media_code = 'Facebook Ads' AND u.utm_content REGEXP '^[0-9]+$'
                  THEN u.utm_content ELSE '' END AS VARCHAR(100)) AS ad_id,
        COALESCE(uad.ad_name, '')            AS ad_name,

        COALESCE(u.client_type, 'Unknown')   AS client_type,
        COALESCE(c.client_type, 'Unknown')   AS c_client_type,
        COALESCE(u.cust_group, 'Unknown')    AS cust_group,
        CASE
            WHEN u.credit_score IS NULL    THEN '01.Missing'
            WHEN u.credit_score <= 580     THEN '02.(0,580]'
            WHEN u.credit_score <= 610     THEN '03.(580,610]'
            WHEN u.credit_score <= 640     THEN '04.(610,640]'
            WHEN u.credit_score <= 700     THEN '05.(640,700]'
            ELSE                                '06.(700,]'
        END                                  AS credit_score_bucket,
        COALESCE(u.cust_group_new, 'Unknown') AS cust_group_new,
        COALESCE(u.scr_bkup_grp, 'Unknown')   AS scr_bkup_grp,

        0 AS impressions,
        0 AS clicks,
        0 AS cost,
        0 AS t_cost,
        0 AS first_open,

        COUNT(DISTINCT u.user_no) AS reg_num,
        SUM(CASE WHEN u.red_flag = 'KO' THEN 1 ELSE 0 END) AS red_num,
        SUM(u.is_login)   AS login_num,
        SUM(u.is_credit)  AS credit_num,
        SUM(u.is_loan)    AS loan_num,

        SUM(u.credit_compelete_count) AS credit_compelete_num,
        SUM(u.credit_line)            AS credit_line,
        SUM(u.credit_confirm_amt)     AS credit_confirm_amt,

        SUM(u.loan_compelete_count)   AS loan_comp_num,
        SUM(u.loan_start_count)       AS loan_start_num,
        SUM(u.loan_approve_count)     AS loan_appr_num,
        SUM(u.loan_approve_amt)       AS loan_appr_amt,
        SUM(u.loan_sign_count)        AS loan_sign_num,
        SUM(u.loan_amt)               AS loan_amt,
        SUM(CASE WHEN u.is_loan > 0 THEN u.credit_line        ELSE 0 END) AS loan_credit_amt,
        SUM(CASE WHEN u.is_loan > 0 THEN u.credit_confirm_amt ELSE 0 END) AS loan_credit_confirm_amt,
        AVG(u.loan_term_avg)          AS loan_term_avg,

        NOW() AS etl_time

    FROM dw_product.dm_user_growth_wide u
    LEFT JOIN (
        SELECT campaign_id,
               MAX(media_code)     AS media_code,
               MAX(client_type)    AS client_type
        FROM dw_product.dm_ads_campaign_daily
        GROUP BY campaign_id
    ) c ON u.utm_campaign = c.campaign_id
    LEFT JOIN campaign_name_latest cn ON cn.campaign_id = u.utm_campaign
    /* 归因 JOIN 只按 ID 对齐、不带日期条件：点击与注册常跨天，
       带上 stat_date 会让隔天注册的用户全部匹配失败退回兜底行。 */
    LEFT JOIN ad_dim_latest uad
           ON uad.ad_id = CASE WHEN c.media_code = 'Facebook Ads'
                                 AND u.utm_content REGEXP '^[0-9]+$'
                               THEN u.utm_content END
    LEFT JOIN ad_group_dim_latest agd
           ON agd.ad_group_id = CASE WHEN c.media_code = 'Facebook Ads'
                                       AND u.utm_group REGEXP '^[0-9]+$'
                                     THEN u.utm_group END
    WHERE (u.organic_flag IS NULL OR u.organic_flag != 1)
      AND u.utm_campaign IS NOT NULL
      AND u.reg_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND u.reg_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
    GROUP BY
        u.reg_date, u.reg_week,
        COALESCE(c.media_code, 'Unknown'),
        u.utm_campaign,
        COALESCE(cn.campaign_name, u.utm_campaign),
        CAST(COALESCE(
            NULLIF(uad.ad_group_id, ''),
            CASE WHEN c.media_code = 'Facebook Ads' AND u.utm_group REGEXP '^[0-9]+$'
                 THEN u.utm_group END,
            ''
        ) AS VARCHAR(100)),
        COALESCE(uad.ad_group_name, agd.ad_group_name, ''),
        CAST(CASE WHEN c.media_code = 'Facebook Ads' AND u.utm_content REGEXP '^[0-9]+$'
                  THEN u.utm_content ELSE '' END AS VARCHAR(100)),
        COALESCE(uad.ad_name, ''),
        COALESCE(u.client_type, 'Unknown'),
        COALESCE(c.client_type, 'Unknown'),
        COALESCE(u.cust_group, 'Unknown'),
        CASE
            WHEN u.credit_score IS NULL    THEN '01.Missing'
            WHEN u.credit_score <= 580     THEN '02.(0,580]'
            WHEN u.credit_score <= 610     THEN '03.(580,610]'
            WHEN u.credit_score <= 640     THEN '04.(610,640]'
            WHEN u.credit_score <= 700     THEN '05.(640,700]'
            ELSE                                '06.(700,]'
        END,
        COALESCE(u.cust_group_new, 'Unknown'),
        COALESCE(u.scr_bkup_grp, 'Unknown')

    UNION ALL

    /* ================= 自然流量（Organic）- 用户指标行 ================= */
    SELECT
        u.reg_date       AS stat_date,
        u.reg_week,
        'Organic'        AS media_code,
        'Organic'        AS campaign_id,
        'Organic'        AS campaign_name,

        /* 自然流量没有广告投放，四列恒为空串（与非 Meta 付费渠道口径一致） */
        ''               AS ad_group_id,
        ''               AS ad_group_name,
        ''               AS ad_id,
        ''               AS ad_name,

        COALESCE(u.client_type, 'Unknown')   AS client_type,
        'Organic'                             AS c_client_type,
        COALESCE(u.cust_group, 'Unknown')    AS cust_group,
        CASE
            WHEN u.credit_score IS NULL    THEN '01.Missing'
            WHEN u.credit_score <= 580     THEN '02.(0,580]'
            WHEN u.credit_score <= 610     THEN '03.(580,610]'
            WHEN u.credit_score <= 640     THEN '04.(610,640]'
            WHEN u.credit_score <= 700     THEN '05.(640,700]'
            ELSE                                '06.(700,]'
        END                                  AS credit_score_bucket,
        COALESCE(u.cust_group_new, 'Unknown') AS cust_group_new,
        COALESCE(u.scr_bkup_grp, 'Unknown')   AS scr_bkup_grp,

        0                AS impressions,
        0                AS clicks,
        0                AS cost,
        0                AS t_cost,
        0                AS first_open,

        COUNT(DISTINCT u.user_no) AS reg_num,
        SUM(CASE WHEN u.red_flag = 'KO' THEN 1 ELSE 0 END) AS red_num,
        SUM(u.is_login)   AS login_num,
        SUM(u.is_credit)  AS credit_num,
        SUM(u.is_loan)    AS loan_num,

        SUM(u.credit_compelete_count) AS credit_compelete_num,
        SUM(u.credit_line)            AS credit_line,
        SUM(u.credit_confirm_amt)     AS credit_confirm_amt,

        SUM(u.loan_compelete_count)   AS loan_comp_num,
        SUM(u.loan_start_count)       AS loan_start_num,
        SUM(u.loan_approve_count)     AS loan_appr_num,
        SUM(u.loan_approve_amt)       AS loan_appr_amt,
        SUM(u.loan_sign_count)        AS loan_sign_num,
        SUM(u.loan_amt)               AS loan_amt,
        SUM(CASE WHEN u.is_loan > 0 THEN u.credit_line        ELSE 0 END) AS loan_credit_amt,
        SUM(CASE WHEN u.is_loan > 0 THEN u.credit_confirm_amt ELSE 0 END) AS loan_credit_confirm_amt,
        AVG(u.loan_term_avg)          AS loan_term_avg,

        NOW() AS etl_time

    FROM dw_product.dm_user_growth_wide u
    WHERE u.organic_flag = 1
      AND u.reg_date >= DATE_SUB(CURRENT_DATE(), INTERVAL 31 DAY)
      AND u.reg_date <= DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
    GROUP BY
        u.reg_date,
        u.reg_week,
        COALESCE(u.client_type, 'Unknown'),
        COALESCE(u.cust_group, 'Unknown'),
        CASE
            WHEN u.credit_score IS NULL    THEN '01.Missing'
            WHEN u.credit_score <= 580     THEN '02.(0,580]'
            WHEN u.credit_score <= 610     THEN '03.(580,610]'
            WHEN u.credit_score <= 640     THEN '04.(610,640]'
            WHEN u.credit_score <= 700     THEN '05.(640,700]'
            ELSE                                '06.(700,]'
        END,
        COALESCE(u.cust_group_new, 'Unknown'),
        COALESCE(u.scr_bkup_grp, 'Unknown')

) t
-- 兜底：理论上内部分支已按 stat_date ∈ [yesterday-30, yesterday] 过滤，
-- 这里再卡一次 cohort_age ∈ [0,30]
WHERE t.stat_date IS NOT NULL
  AND DATEDIFF(DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY), t.stat_date) BETWEEN 0 AND 30
;
