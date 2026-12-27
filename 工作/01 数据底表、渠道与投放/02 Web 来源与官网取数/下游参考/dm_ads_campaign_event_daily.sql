CREATE TABLE IF NOT EXISTS dw_product.dm_ads_campaign_event_daily (

  /* 时间 */
  stat_date DATE,
  reg_week VARCHAR(20),

  /* 渠道 */
  media_code VARCHAR(50),
  campaign_id VARCHAR(100),
  campaign_name VARCHAR(255),

  /* 广告组 / 广告维度：仅 Meta 有值，其余渠道恒为空串 ''。
     广告行来自 dm_ads_campaign_daily；用户事件行来自归因 UTM（utm_group / utm_content），
     归因不上的用户落在 ad_id='' 的兜底行上，保证 SUM 到 campaign 级仍然守恒。 */
  ad_group_id VARCHAR(100) COMMENT 'Meta adset_id；非 Meta 或未归因为空串',
  ad_group_name VARCHAR(512) COMMENT 'Meta adset_name；非 Meta 或未归因为空串',
  ad_id VARCHAR(100) COMMENT 'Meta ad_id；非 Meta 或未归因为空串',
  ad_name VARCHAR(512) COMMENT 'Meta ad_name；非 Meta 或未归因为空串',

  /* 用户维度（广告指标行均为 'ALL'） */
  client_type VARCHAR(20),
  c_client_type VARCHAR(20) COMMENT 'campaign 维度 client_type（来自 dm_ads_campaign_daily）',
  cust_group VARCHAR(50),
  day_of_week VARCHAR(10) COMMENT '星期几（1.Mon~7.Sun，基于 stat_date / evt_date 派生）',
  credit_score_bucket VARCHAR(20),
  cust_group_new VARCHAR(50) COMMENT '新版客户分组（result301.custGroup_new）',
  scr_bkup_grp VARCHAR(50) COMMENT '备用评分分组（result301.scr_bkup_grp）',

  /* 广告指标（仅 cust_group='ALL' 行有值） */
  impressions BIGINT,
  clicks BIGINT,
  cost DECIMAL(18,2),
  t_cost DECIMAL(18,2) COMMENT '含税成本（来自 dm_ads_campaign_daily.t_cost）',
  first_open BIGINT,

  /* 用户指标（按事件发生日聚合） */
  reg_num BIGINT,
  red_num BIGINT,
  login_num BIGINT,
  credit_num BIGINT,
  loan_num BIGINT,

  credit_compelete_num BIGINT,
  credit_line BIGINT,
  credit_confirm_amt BIGINT,

  /* 放款相关 */
  loan_comp_num BIGINT,
  loan_start_num BIGINT,
  loan_appr_num BIGINT,
  loan_appr_amt DECIMAL(18,2) COMMENT '动支审批通过金额（credit_status=A 的动支申请金额合计）',
  loan_sign_num BIGINT,
  loan_amt DECIMAL(18,2),

  loan_credit_amt DECIMAL(18,2),
  loan_credit_confirm_amt DECIMAL(18,2),
  loan_term_avg DECIMAL(18,4),

  loan_tan_avg DECIMAL(18,4) COMMENT '平均利率(TAN)均值',

  /* ETL */
  etl_time DATETIME,

  /* 媒体主转化（仅广告指标行有值，用户事件行为 NULL；来自 dm_ads_campaign_daily，2026-11-20 起有值） */
  primary_conversions      DECIMAL(20,4) COMMENT '媒体回传的主转化次数；事件因广告而异，跨广告 SUM 是不同事件的混合计数；仅 Meta/Google/TikTok',
  primary_conversion_value DECIMAL(20,4) COMMENT '媒体回传的主转化价值，媒体原值未换汇；仅 Meta/Google/TikTok'
)
PROPERTIES (
  "replication_num" = "3"
);

/* 存量环境补列：CREATE TABLE IF NOT EXISTS 不会为已存在表补列，故显式 ALTER。
   列已存在时报错，由调度 continue-on-error 吞掉（幂等）。 */
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN t_cost DECIMAL(18,2) AFTER cost;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN loan_appr_amt DECIMAL(18,2) AFTER loan_appr_num;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN ad_group_id   VARCHAR(100) AFTER campaign_name;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN ad_group_name VARCHAR(512) AFTER ad_group_id;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN ad_id         VARCHAR(100) AFTER ad_group_name;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN ad_name       VARCHAR(512) AFTER ad_id;
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN primary_conversions      DECIMAL(20,4) COMMENT '媒体回传的主转化次数；事件因广告而异，跨广告 SUM 是不同事件的混合计数；仅 Meta/Google/TikTok';
ALTER TABLE dw_product.dm_ads_campaign_event_daily ADD COLUMN primary_conversion_value DECIMAL(20,4) COMMENT '媒体回传的主转化价值，媒体原值未换汇；仅 Meta/Google/TikTok';


/* 源表【2026-09-10】：LPS 侧改直连 ods_product.jet_ucs_lps_user / jet_ucs_lps_login_log /
   jet_lps_lps_flow_pre / jet_lps_lps_flow_credit / jet_lps_lps_flow_drawdown。
   原先的 dw_product.view_lps_* 指向外部 catalog datalake_s3t_catalog，落后现实最多近 2 小时，
   且历史数据仍在回填（同一条 SQL 相隔几秒跑两次，连上周的值都能对不上）；ods 同源且只落后 1 分钟。
   注意 view_lps_flow_credit 自带 del_flag = 0，直连后已在下方三处 flow_credit 的 WHERE 里补回。
   dm_ads_campaign_daily 是 dw 层多渠道聚合表，ods 无等价物，保持不变。 */

/* 统计窗口【2026-09-21：90 -> 360 天】
   全文共七处窗口，分属广告指标行与注册/登录/授信/预审/放款/签约六类用户事件行，
   必须同改：只放宽其中一部分会让广告行与用户行的覆盖区间错位，早期日期上漏斗只剩单边数据。

   实际覆盖受源表可得性限制，目前达不到 360 天：
     - 广告指标行：dm_ads_campaign_daily 最早 2026-03-03
     - 用户事件行：jet_ucs_lps_login_log 与 jet_lps_lps_flow_* 最早 2025-11-25
   写 360 的语义是「取满可得范围」，不会报错，随数据积累自然延展。

   本表是 INSERT OVERWRITE 全量重建，改窗口即全表重刷，不需要单独补数。 */

/* 显式列名列表：与 SELECT 顺序一对一映射，DDL 列序变动不影响本 INSERT 写入正确列 */
INSERT OVERWRITE TABLE dw_product.dm_ads_campaign_event_daily (
  stat_date,
  reg_week,
  media_code,
  campaign_id,
  campaign_name,
  ad_group_id,
  ad_group_name,
  ad_id,
  ad_name,
  client_type,
  c_client_type,
  cust_group,
  day_of_week,
  credit_score_bucket,
  cust_group_new,
  scr_bkup_grp,
  impressions,
  clicks,
  cost,
  t_cost,
  first_open,
  reg_num,
  red_num,
  login_num,
  credit_num,
  loan_num,
  credit_compelete_num,
  credit_line,
  credit_confirm_amt,
  loan_comp_num,
  loan_start_num,
  loan_appr_num,
  loan_appr_amt,
  loan_sign_num,
  loan_amt,
  loan_credit_amt,
  loan_credit_confirm_amt,
  loan_term_avg,
  loan_tan_avg,
  etl_time,
  primary_conversions,
  primary_conversion_value
)

/* campaign 改名后，若各分支各自取名（MAX 取字典序最大），同一 campaign_id 会带着新旧两个名字
   写进结果表，报表上拆成两行。这里按 campaign_id 统一取最近跑批日的名称，供各分支共用。 */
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
    SELECT media_code, ad_id, ad_group_id, ad_group_name, ad_name
    FROM (
        SELECT
            media_code, ad_id, ad_group_id, ad_group_name, ad_name,
            ROW_NUMBER() OVER (
                PARTITION BY media_code, ad_id
                ORDER BY stat_date DESC, ad_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE COALESCE(ad_id, '') <> ''
    ) x
    WHERE rn = 1
),

/* 广告组维表：给「只归因到广告组、没归因到具体广告」的用户补名称。 */
ad_group_dim_latest AS (
    SELECT media_code, ad_group_id, ad_group_name
    FROM (
        SELECT
            media_code, ad_group_id, ad_group_name,
            ROW_NUMBER() OVER (
                PARTITION BY media_code, ad_group_id
                ORDER BY stat_date DESC, ad_group_name DESC
            ) AS rn
        FROM dw_product.dm_ads_campaign_daily
        WHERE COALESCE(ad_group_id, '') <> ''
    ) x
    WHERE rn = 1
),

/* Google PMax：资产组 ID -> 广告 ID。
   PMax 在 Google 侧没有广告层，用户侧 utm_content 回传的是**资产组 ID**，
   直接当广告 ID 用会整份归因落空。实测该账户下资产组与广告严格 1:1，
   故翻译一次即可，PMax 与其余类型一样留在 ad 层。
   判别依据是上游的 ad_type 列（2026-09-21 新增，正为此而设）。 */
pmax_map AS (
    SELECT media_code, ad_group_id AS asset_group_id, MAX(ad_id) AS ad_id
    FROM dw_product.dm_ads_campaign_daily
    WHERE ad_type = 'PERFORMANCE_MAX'
      AND COALESCE(ad_group_id, '') <> ''
      AND COALESCE(ad_id, '') <> ''
    GROUP BY 1, 2
),

/* 已下钻到 ad 层的渠道清单，由数据本身决定而非写死名单。
   用户侧要用它判断「该渠道的 utm_content 是否该还原成广告」：未下钻的渠道
   上游没有 ad 级行，归因出 ad_id 也无行可对，只会凭空造出对不上的孤儿行。 */
drilled_media AS (
    SELECT DISTINCT media_code
    FROM dw_product.dm_ads_campaign_daily
    WHERE COALESCE(ad_id, '') <> ''
),

campaign_dim AS (
    SELECT d.campaign_id,
           MAX(d.media_code)       AS media_code,
           MAX(cnl.campaign_name)  AS campaign_name,
           MAX(d.client_type)      AS client_type
    FROM dw_product.dm_ads_campaign_daily d
    LEFT JOIN campaign_name_latest cnl ON cnl.campaign_id = d.campaign_id
    WHERE d.media_code != 'Organic'
    GROUP BY d.campaign_id
),

/* ========== 用户维度（直接从原始表构建） ========== */
user_dim AS (
    SELECT
        u.user_no,
        CASE
            WHEN u.client_type = 'H5' AND (u.user_agent LIKE '%iPhone%' OR u.user_agent LIKE '%iPad%' OR u.user_agent LIKE '%iPod%' OR u.user_agent LIKE '%Macintosh%') THEN 'iOS-H5'
            WHEN u.client_type = 'H5' AND u.user_agent LIKE '%Android%' THEN 'Android-H5'
            WHEN u.client_type = 'H5' THEN 'H5'
            ELSE COALESCE(u.client_type, 'Unknown')
        END AS client_type,
        COALESCE(cd.client_type, 'Unknown') AS c_client_type,
        DATE(u.created_time)                AS reg_date,
        u.red_flag,

        CASE WHEN ch.organic_flag = 1 THEN 'Organic'
             ELSE COALESCE(cd.media_code, 'Unknown')
        END AS media_code,
        CASE WHEN ch.organic_flag = 1 THEN 'Organic'
             ELSE ch.utm_campaign
        END AS campaign_id,
        CASE WHEN ch.organic_flag = 1 THEN 'Organic'
             ELSE COALESCE(cd.campaign_name, ch.utm_campaign)
        END AS campaign_name,

        /* ---- 广告归因：用户侧没有 ad_id 列，靠 UTM 约定还原 ----
           utm_content = 广告ID、utm_group = 广告组ID。两个限制条件缺一不可：
             1) 必须是 Meta。Google PMax 会把 assetgroupid 写进 utm_group 并同步到
                utm_content，同样是纯数字，不限渠道会把 Google 的资产组当成 Meta 广告。
                cd.media_code 只覆盖付费渠道，Organic 用户 join 不上，天然落空串。
             2) 必须是纯数字。该字段历史上混入过 JSON 等脏值。
           两条不满足就落空串兜底行，事件数不会丢，只是不细分到广告。

           【2026-09-23】归因结果必须能在广告维表里查到，查不到就落回 campaign 兜底行。
           原先只要 utm_content 是数字就直接当 ad_id 用、从不校验该广告是否存在，
           【2026-09-23】纯数字校验换成「长度 <= 100」：H5 渠道的 utm_content
           可以是人工约定的创意标签（Mavriq 的 Incredibile / notizia、
           Immobiliare 的 Banner），不是数字也该归因。脱靶的脏值不靠这道校验挡：
           归因表里有 2,768 行疑似 JSON（最长 1,409 字符）与未替换的 {{ad.id}} 宏，
           JSON 被长度闸门挡掉，其余脏值则匹配不上任何真实广告、自然落回兜底行。
           100 也正是 ad_id 的列宽。
           会造出「有转化、零花费、无名称」的幽灵广告行。实测全期 4,750 行、
           4,701 注册（1.4%）落在这类行上，来源是上游没有 ad 级数据的历史时期：
           TikTok 2026-08-05 之前投的是 MANUAL（被主表的 ad_type != 'MANUAL' 滤掉），
           Google 的 ad 级数据从 2026-04-18 才开始，而用户侧 utm_content 一直有值。
           改成走 uad / agd 反查后总量不变（这些转化回到兜底行），只是不再细分到广告。
           副作用：ad_id 非空时 ad_name 必然有值，两者同源于 uad。

           ad_group_id 优先从 ad_dim_latest 按 ad_id 反查，保证与广告行的层级归属完全一致；
           反查不到再退回 agd（同样是查得到的真实广告组），
           避免出现「有广告却没有广告组」的矛盾行。 */
        CAST(COALESCE(NULLIF(uad.ad_group_id, ''), agd.ad_group_id, '') AS VARCHAR(100)) AS ad_group_id,
        COALESCE(uad.ad_group_name, agd.ad_group_name, '') AS ad_group_name,
        CAST(COALESCE(uad.ad_id, '') AS VARCHAR(100)) AS ad_id,
        COALESCE(uad.ad_name, '') AS ad_name,

        COALESCE(r.cust_group, 'Unknown')   AS cust_group,
        CASE
            WHEN cr.credit_score IS NULL THEN '01.Missing'
            WHEN cr.credit_score <= 580  THEN '02.(0,580]'
            WHEN cr.credit_score <= 610  THEN '03.(580,610]'
            WHEN cr.credit_score <= 640  THEN '04.(610,640]'
            WHEN cr.credit_score <= 700  THEN '05.(640,700]'
            ELSE '06.(700,]'
        END AS credit_score_bucket,
        COALESCE(r.cust_group_new, 'Unknown') AS cust_group_new,
        COALESCE(r.scr_bkup_grp, 'Unknown')   AS scr_bkup_grp

    FROM ods_product.jet_ucs_lps_user u

    INNER JOIN (
        SELECT user_no,
               ANY_VALUE(utm_campaign) AS utm_campaign,
               ANY_VALUE(utm_content)  AS utm_content,
               ANY_VALUE(utm_group)    AS utm_group,
               ANY_VALUE(organic_flag) AS organic_flag
        FROM ods_market.jet_mos_mos_user_register_attribution
        GROUP BY user_no
    ) ch ON u.user_no = ch.user_no

    LEFT JOIN campaign_dim cd
        ON ch.utm_campaign = cd.campaign_id

    /* 归因 JOIN 只按 ID 对齐、不带日期条件：点击与注册常跨天，
       带上日期会让隔天注册的用户全部匹配失败退回兜底行。 */
    /* drilled_media / pmax_map 必须排在 uad 之前：下面两条 JOIN 的 ON 里要用到它们 */
    LEFT JOIN drilled_media dm ON dm.media_code = cd.media_code
    LEFT JOIN pmax_map      pm ON pm.media_code = cd.media_code
                            AND pm.asset_group_id = ch.utm_content
    LEFT JOIN ad_dim_latest uad
        ON uad.media_code = cd.media_code
        AND uad.ad_id = CASE WHEN dm.media_code IS NOT NULL
                                 AND LENGTH(TRIM(COALESCE(ch.utm_content, ''))) BETWEEN 1 AND 100
                               THEN COALESCE(pm.ad_id, TRIM(ch.utm_content)) END
    LEFT JOIN ad_group_dim_latest agd
        ON agd.media_code = cd.media_code
        AND agd.ad_group_id = CASE WHEN dm.media_code IS NOT NULL
                                       AND LENGTH(TRIM(COALESCE(ch.utm_group, ''))) BETWEEN 1 AND 100
                                     THEN TRIM(ch.utm_group) END

    LEFT JOIN (
        SELECT user_no,
               ANY_VALUE(JSON_UNQUOTE(JSON_EXTRACT(result301, '$.custGroup')))     AS cust_group,
               ANY_VALUE(JSON_UNQUOTE(JSON_EXTRACT(result301, '$.custGroup_new'))) AS cust_group_new,
               ANY_VALUE(JSON_UNQUOTE(JSON_EXTRACT(result301, '$.scr_bkup_grp')))  AS scr_bkup_grp
        FROM ods_risk.jet_apv_ap_apply
        GROUP BY user_no
    ) r ON u.user_no = r.user_no

    LEFT JOIN (
        SELECT user_no, MAX(a_card_score_bkup) AS credit_score
        FROM ods_product.jet_lps_lps_flow_credit
        WHERE del_flag = 0
        GROUP BY user_no
    ) cr ON u.user_no = cr.user_no

    WHERE ch.organic_flag = 1 OR ch.utm_campaign IS NOT NULL
),

/* ========== 授信额度（按用户去重，用于动支关联） ========== */
user_credit AS (
    SELECT user_no,
           MAX(credit_line)           AS credit_line,
           MAX(credit_confirm_amount) AS credit_confirm_amt
    FROM ods_product.jet_lps_lps_flow_credit
    WHERE del_flag = 0
      AND credit_status = 'A'
    GROUP BY user_no
)


SELECT * FROM (

    /* ================= 广告指标行 (cust_group = 'ALL') ================= */
    SELECT
        a.stat_date,
        a.reg_week,
        a.media_code,
        a.campaign_id,
        /* 取最新名称；外层 MAX 只是为了满足聚合语法，cn 每个 campaign_id 只有一行，结果唯一 */
        MAX(COALESCE(cn.campaign_name, a.campaign_name))  AS campaign_name,

        /* 广告维度直接透传上游。非 Meta 渠道上游即为空串，无需特殊处理。 */
        COALESCE(a.ad_group_id, '')                       AS ad_group_id,
        MAX(COALESCE(ad.ad_group_name, a.ad_group_name, '')) AS ad_group_name,
        COALESCE(a.ad_id, '')                             AS ad_id,
        MAX(COALESCE(ad.ad_name, a.ad_name, ''))          AS ad_name,

        'ALL' AS client_type,
        COALESCE(a.client_type, 'Unknown') AS c_client_type,
        'ALL' AS cust_group,
        a.day_of_week,
        'ALL' AS credit_score_bucket,
        'ALL' AS cust_group_new,
        'ALL' AS scr_bkup_grp,

        SUM(a.impressions)        AS impressions,
        SUM(a.clicks)             AS clicks,
        ROUND(SUM(a.cost), 2)     AS cost,
        ROUND(SUM(a.t_cost), 2)   AS t_cost,
        SUM(a.first_open)         AS first_open,

        0 AS reg_num,        0 AS red_num,
        0 AS login_num,      0 AS credit_num,       0 AS loan_num,
        0 AS credit_compelete_num, 0 AS credit_line, 0 AS credit_confirm_amt,
        0 AS loan_comp_num,  0 AS loan_start_num,
        0 AS loan_appr_num,  0 AS loan_appr_amt,  0 AS loan_sign_num,    0 AS loan_amt,
        0 AS loan_credit_amt, 0 AS loan_credit_confirm_amt, 0 AS loan_term_avg,
        CAST(0 AS DECIMAL(18,4)) AS loan_tan_avg,

        NOW() AS etl_time,

        SUM(a.primary_conversions)      AS primary_conversions,
        SUM(a.primary_conversion_value) AS primary_conversion_value

    FROM dw_product.dm_ads_campaign_daily a
    LEFT JOIN campaign_name_latest cn ON cn.campaign_id = a.campaign_id
    LEFT JOIN ad_dim_latest        ad ON ad.media_code = a.media_code
                                     AND ad.ad_id      = a.ad_id AND COALESCE(a.ad_id, '') <> ''
    WHERE a.stat_date >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
      AND a.media_code != 'Organic'
    GROUP BY a.stat_date, a.reg_week, a.media_code, a.campaign_id, COALESCE(a.client_type, 'Unknown'), a.day_of_week,
             COALESCE(a.ad_group_id, ''), COALESCE(a.ad_id, '')

    UNION ALL

    /* ================= 用户事件指标行（直接从原始表，按事件日切面） ================= */
    SELECT
        evt_date           AS stat_date,
        CONCAT(YEARWEEK(evt_date, 1) DIV 100, 'W',
               LPAD(YEARWEEK(evt_date, 1) % 100, 2, '0')) AS reg_week,
        media_code, campaign_id, campaign_name,
        ad_group_id, ad_group_name, ad_id, ad_name,
        client_type, c_client_type,
        cust_group,
        CASE WEEKDAY(evt_date)
            WHEN 0 THEN '1.Mon'
            WHEN 1 THEN '2.Tue'
            WHEN 2 THEN '3.Wed'
            WHEN 3 THEN '4.Thu'
            WHEN 4 THEN '5.Fri'
            WHEN 5 THEN '6.Sat'
            WHEN 6 THEN '7.Sun'
        END AS day_of_week,
        credit_score_bucket,
        cust_group_new,
        scr_bkup_grp,

        0 AS impressions, 0 AS clicks, 0 AS cost, 0 AS t_cost, 0 AS first_open,

        SUM(reg_num)              AS reg_num,
        SUM(red_num)              AS red_num,
        SUM(login_num)            AS login_num,
        SUM(credit_num)           AS credit_num,
        SUM(loan_num)             AS loan_num,
        SUM(credit_compelete_num) AS credit_compelete_num,
        SUM(credit_line)          AS credit_line,
        SUM(credit_confirm_amt)   AS credit_confirm_amt,
        SUM(loan_comp_num)        AS loan_comp_num,
        SUM(loan_start_num)       AS loan_start_num,
        SUM(loan_appr_num)        AS loan_appr_num,
        SUM(loan_appr_amt)        AS loan_appr_amt,
        SUM(loan_sign_num)        AS loan_sign_num,
        SUM(loan_amt)             AS loan_amt,
        SUM(loan_credit_amt)      AS loan_credit_amt,
        SUM(loan_credit_confirm_amt) AS loan_credit_confirm_amt,
        AVG(NULLIF(loan_term_avg, 0)) AS loan_term_avg,
        AVG(NULLIF(loan_tan_avg, 0)) AS loan_tan_avg,

        NOW() AS etl_time,

        CAST(NULL AS DECIMAL(20,4)) AS primary_conversions,
        CAST(NULL AS DECIMAL(20,4)) AS primary_conversion_value

    FROM (

        /* ---------- 1. 注册事件 (事件日 = DATE(created_time)) ---------- */
        SELECT
            ud.reg_date      AS evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            COUNT(DISTINCT ud.user_no)                            AS reg_num,
            SUM(CASE WHEN ud.red_flag = 'KO' THEN 1 ELSE 0 END) AS red_num,
            0 AS login_num,      0 AS credit_num,       0 AS loan_num,
            0 AS credit_compelete_num, 0 AS credit_line, 0 AS credit_confirm_amt,
            0 AS loan_comp_num,  0 AS loan_start_num,
            0 AS loan_appr_num,  0 AS loan_appr_amt,  0 AS loan_sign_num,    0 AS loan_amt,
            0 AS loan_credit_amt, 0 AS loan_credit_confirm_amt, 0 AS loan_term_avg,
            CAST(0 AS DECIMAL(18,4)) AS loan_tan_avg

        FROM user_dim ud
        WHERE ud.reg_date >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
        GROUP BY ud.reg_date,
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

        UNION ALL

        /* ---------- 2. 登录事件 (事件日 = DATE(login_log.created_time)) ---------- */
        SELECT
            DATE(l.created_time) AS evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            0, 0,
            COUNT(DISTINCT l.user_no) AS login_num,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

        FROM ods_product.jet_ucs_lps_login_log l
        INNER JOIN user_dim ud ON l.user_no = ud.user_no
        WHERE l.success_flag = 1
          AND DATE(l.created_time) >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
        GROUP BY DATE(l.created_time),
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

        UNION ALL

        /* ---------- 3. 授信事件 (事件日 = DATE(flow_credit.created_time)) ---------- */
        SELECT
            DATE(c.created_time) AS evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            0, 0, 0,
            COUNT(DISTINCT CASE WHEN c.credit_status = 'A' THEN c.user_no END) AS credit_num,
            0,
            COUNT(DISTINCT c.user_no) AS credit_compelete_num,
            SUM(CASE WHEN c.credit_status = 'A' THEN c.credit_line ELSE 0 END) AS credit_line,
            SUM(CASE WHEN c.credit_status = 'A' THEN c.credit_confirm_amount ELSE 0 END) AS credit_confirm_amt,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0

        FROM ods_product.jet_lps_lps_flow_credit c
        INNER JOIN user_dim ud ON c.user_no = ud.user_no
        WHERE c.del_flag = 0
          AND DATE(c.created_time) >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
        GROUP BY DATE(c.created_time),
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

        UNION ALL

        /* ---------- 4. 动支发起事件 (事件日 = DATE(flow_pre.created_time)) ---------- */
        SELECT
            DATE(p.created_time) AS evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            0, 0, 0, 0, 0, 0, 0, 0, 0,
            COUNT(DISTINCT p.user_no) AS loan_start_num,
            0, 0, 0, 0, 0, 0, 0, 0

        FROM ods_product.jet_lps_lps_flow_pre p
        INNER JOIN user_dim ud ON p.user_no = ud.user_no
        WHERE p.flow_type = 'LR'
          AND DATE(p.created_time) >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
        GROUP BY DATE(p.created_time),
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

        UNION ALL

        /* ---------- 5. 动支审批事件 (事件日 = DATE(appr_finished_time)) ---------- */
        SELECT
            DATE(d.appr_finished_time) AS evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            0, 0, 0, 0, 0, 0, 0, 0,
            COUNT(1)                                               AS loan_comp_num,
            0,
            COUNT(CASE WHEN d.credit_status = 'A' THEN 1 END)     AS loan_appr_num,
            SUM(CASE WHEN d.credit_status = 'A' THEN d.loan_amount END) AS loan_appr_amt,
            0, 0,
            0, 0, 0, 0

        FROM ods_product.jet_lps_lps_flow_drawdown d
        INNER JOIN user_dim ud ON d.user_no = ud.user_no
        WHERE d.appr_finished_time IS NOT NULL
          AND DATE(d.appr_finished_time) >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
        GROUP BY DATE(d.appr_finished_time),
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

        UNION ALL

        /* ---------- 6. 动支签约/放款事件 (事件日 = DATE(contact_sign_time)) ----------
           先按 (事件日, user_no) 预聚合动支明细，再关联用户维度和授信额度，
           避免 user_credit 多对多导致金额重复计算
        */
        SELECT
            dl.evt_date,
            ud.media_code, ud.campaign_id, ud.campaign_name,
            ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
            ud.client_type, ud.c_client_type,
            ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp,

            0, 0, 0, 0,
            SUM(dl.loan_num)                    AS loan_num,
            0, 0, 0, 0, 0, 0, 0,
            COUNT(dl.user_no)                       AS loan_sign_num,
            SUM(dl.loan_amt)                        AS loan_amt,
            SUM(COALESCE(uc.credit_line, 0))        AS loan_credit_amt,
            SUM(COALESCE(uc.credit_confirm_amt, 0)) AS loan_credit_confirm_amt,
            AVG(dl.loan_term)                         AS loan_term_avg,
            AVG(dl.loan_tan_avg)                       AS loan_tan_avg

        FROM (
            SELECT
                DATE(d.contact_sign_time) AS evt_date,
                d.user_no,
                1 AS loan_num,
                SUM(d.loan_amount)                                          AS loan_amt,
                AVG(d.loan_term)                                            AS loan_term,
                AVG(d.loan_tan)                                             AS loan_tan_avg
            FROM ods_product.jet_lps_lps_flow_drawdown d
            WHERE d.contact_sign_time IS NOT NULL
              AND DATE(d.contact_sign_time) >= DATE_SUB(CURDATE(), INTERVAL 360 DAY)
            GROUP BY DATE(d.contact_sign_time), d.user_no
        ) dl
        INNER JOIN user_dim ud ON dl.user_no = ud.user_no
        LEFT  JOIN user_credit uc ON dl.user_no = uc.user_no
        GROUP BY dl.evt_date,
                 ud.media_code, ud.campaign_id, ud.campaign_name,
                 ud.ad_group_id, ud.ad_group_name, ud.ad_id, ud.ad_name,
                 ud.client_type, ud.c_client_type,
                 ud.cust_group, ud.credit_score_bucket, ud.cust_group_new, ud.scr_bkup_grp

    ) events
    GROUP BY evt_date, media_code, campaign_id, campaign_name,
             ad_group_id, ad_group_name, ad_id, ad_name,
             client_type, c_client_type, cust_group, credit_score_bucket,
             cust_group_new, scr_bkup_grp,
             CASE WEEKDAY(evt_date)
                 WHEN 0 THEN '1.Mon'
                 WHEN 1 THEN '2.Tue'
                 WHEN 2 THEN '3.Wed'
                 WHEN 3 THEN '4.Thu'
                 WHEN 4 THEN '5.Fri'
                 WHEN 5 THEN '6.Sat'
                 WHEN 6 THEN '7.Sun'
             END

) t;
