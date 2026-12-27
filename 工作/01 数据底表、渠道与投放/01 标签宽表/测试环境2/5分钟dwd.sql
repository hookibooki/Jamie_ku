-- Stg2 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- dws_product_user_tag_wide 的 ROW_NUMBER 用户粒度中间层。
-- 调度顺序：5分钟prepare -> 本文件17个中间表刷新 -> 5分钟insert。
-- 每次仅加工 stg_product_user_tag_changed_user 最近24小时涉及的用户，
-- 但对这些用户回看源表完整历史，以保持原宽表“最新/最早记录”口径。

-- 01. ods_product_stg2.jet_ucs_lps_user_ext
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_user_ext (
    user_no VARCHAR(64) NOT NULL,
    marital_status VARCHAR(64) NULL,
    occupation VARCHAR(256) NULL,
    job_position VARCHAR(128) NULL,
    net_monthly_income DECIMAL(18, 2) NULL,
    gross_annual_income DECIMAL(18, 2) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_user_ext
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
ranked AS (
    SELECT
        e.user_no,
        e.marital_status,
        e.occupation,
        e.job_position,
        TRY_CAST(TRIM(CAST(e.net_monthly_income AS STRING)) AS DECIMAL(18, 2)) AS net_monthly_income,
        TRY_CAST(TRIM(CAST(e.gross_annual_income AS STRING)) AS DECIMAL(18, 2)) AS gross_annual_income,
        ROW_NUMBER() OVER (
            PARTITION BY e.user_no
            ORDER BY COALESCE(e.updated_time, e.created_time) DESC
        ) AS rn
    FROM ods_product_stg2.jet_ucs_lps_user_ext e
    INNER JOIN changed_user_ids c ON e.user_no = c.user_no
    WHERE e.del_flag = 0
)
SELECT user_no, marital_status, occupation, job_position, net_monthly_income, gross_annual_income
FROM ranked
WHERE rn = 1;

-- 02. dw_market_stg2.dm_user_register_attribution
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_reg_attr (
    user_no VARCHAR(64) NOT NULL,
    utm_source_new VARCHAR(256) NULL,
    client_type_detail VARCHAR(64) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_reg_attr
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
ranked AS (
    SELECT
        a.user_no,
        a.utm_source_new,
        a.client_type_detail,
        ROW_NUMBER() OVER (
            PARTITION BY a.user_no
            ORDER BY COALESCE(a.updated_time, a.created_time) DESC
        ) AS rn
    FROM dw_market_stg2.dm_user_register_attribution a
    INNER JOIN changed_user_ids c ON a.user_no = c.user_no
)
SELECT user_no, utm_source_new, client_type_detail
FROM ranked
WHERE rn = 1;

-- 03. ods_market_stg2.jet_mos_mos_user_complete_attribution
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_comp_attr (
    user_no VARCHAR(64) NOT NULL,
    comp_utm_source VARCHAR(512) NULL,
    comp_client_type VARCHAR(64) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_comp_attr
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
ranked AS (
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
    INNER JOIN changed_user_ids c ON a.user_no = c.user_no
)
SELECT user_no, comp_utm_source, comp_client_type
FROM ranked
WHERE rn = 1;

-- 04. dw_product_stg2.dwd_lps_flow_pre
-- 同时承接：最新AP、LR最晚发起时间、是否有LR、历史是否出现IBAN完成时间。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_flow_pre (
    user_no VARCHAR(64) NOT NULL,
    apply_amount DECIMAL(18, 2) NULL,
    personal_time DATETIME NULL,
    work_time DATETIME NULL,
    family_time DATETIME NULL,
    iban_time DATETIME NULL,
    client_type_detail VARCHAR(64) NULL,
    loan_start_time DATETIME NULL,
    has_lr_flow TINYINT NULL,
    has_iban_time TINYINT NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_flow_pre
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
flow_rows AS (
    SELECT p.*
    FROM dw_product_stg2.dwd_lps_flow_pre p
    INNER JOIN changed_user_ids c ON p.user_no = c.user_no
),
ap_ranked AS (
    SELECT
        p.user_no,
        TRY_CAST(TRIM(CAST(p.apply_amount AS STRING)) AS DECIMAL(18, 2)) AS apply_amount,
        p.personal_time,
        p.work_time,
        p.family_time,
        p.iban_time,
        p.client_type_detail,
        ROW_NUMBER() OVER (
            PARTITION BY p.user_no
            ORDER BY COALESCE(p.updated_time, p.created_time) DESC
        ) AS rn
    FROM flow_rows p
    WHERE p.flow_type = 'AP'
),
flow_agg AS (
    SELECT
        user_no,
        MAX(CASE WHEN flow_type = 'LR' THEN start_draw_time END) AS loan_start_time,
        MAX(CASE WHEN flow_type = 'LR' THEN 1 ELSE 0 END) AS has_lr_flow,
        MAX(CASE WHEN iban_time IS NOT NULL THEN 1 ELSE 0 END) AS has_iban_time
    FROM flow_rows
    GROUP BY user_no
)
SELECT
    a.user_no,
    p.apply_amount,
    p.personal_time,
    p.work_time,
    p.family_time,
    p.iban_time,
    p.client_type_detail,
    a.loan_start_time,
    a.has_lr_flow,
    a.has_iban_time
FROM flow_agg a
LEFT JOIN ap_ranked p
    ON a.user_no = p.user_no
   AND p.rn = 1;

-- 05. ods_product_stg2.jet_ucs_lps_login_log
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_login (
    user_no VARCHAR(64) NOT NULL,
    referrer_group VARCHAR(256) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_login
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
web_referrer_group_one AS (
SELECT user_no, referrer_group
FROM (
    SELECT u.user_no, w.referrer_group,
           ROW_NUMBER() OVER (
               PARTITION BY u.user_no ORDER BY w.created_time DESC, w.id DESC
           ) AS web_rn
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids affected ON u.user_no = affected.user_no
    INNER JOIN ods_product_stg2.jet_lps_lps_web_source w
        ON u.inner_device_id = w.inner_device_id
    WHERE u.inner_device_id IS NOT NULL AND u.inner_device_id <> ''
) web_ranked
WHERE web_rn = 1
),
ranked AS (
    SELECT
        l.user_no,
        CASE
            WHEN UPPER(TRIM(l.client_type)) IN ('ANDROID', 'IOS') THEN 'APP'
            ELSE CONCAT(
                CASE
                    WHEN LOWER(COALESCE(l.landing_url, '')) LIKE '%entry%' THEN 'PC-'
                    ELSE ''
                END,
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
    INNER JOIN changed_user_ids c ON l.user_no = c.user_no
    WHERE l.del_flag = 0
      AND l.register_flag = 1
      AND l.success_flag = 1
)
SELECT c.user_no,
/* referrer_group：ODS字段优先，空值或OV回退原逻辑 */
CASE WHEN NULLIF(TRIM(wg.referrer_group), '') IS NOT NULL
          AND UPPER(TRIM(wg.referrer_group)) <> 'OV'
    THEN wg.referrer_group
    ELSE COALESCE(r.referrer_group, 'OV')
END AS referrer_group
FROM changed_user_ids c
LEFT JOIN ranked r ON c.user_no = r.user_no AND r.rn = 1
LEFT JOIN web_referrer_group_one wg ON c.user_no = wg.user_no;

-- 06. ods_product_stg2.jet_ucs_ucs_user_agent_info
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_agent (
    user_no VARCHAR(64) NOT NULL,
    device_brand VARCHAR(128) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_agent
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
ranked AS (
    SELECT
        p.user_no,
        p.device_brand,
        ROW_NUMBER() OVER (
            PARTITION BY p.user_no
            ORDER BY COALESCE(p.updated_time, p.created_time) DESC
        ) AS rn
    FROM ods_product_stg2.jet_ucs_ucs_user_agent_info p
    INNER JOIN changed_user_ids c ON p.user_no = c.user_no
)
SELECT user_no, device_brand
FROM ranked
WHERE rn = 1;

-- 07. ods_product_stg2.jet_lps_lps_flow_credit
-- 同一来源保留原SQL的三套不同排序：状态最新、额度最新、确认额度优先。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_flow_credit (
    user_no VARCHAR(64) NOT NULL,
    apply_req_no VARCHAR(128) NULL,
    comp_time DATETIME NULL,
    credit_status VARCHAR(32) NULL,
    appr_finished_time DATETIME NULL,
    credit_pass_time DATETIME NULL,
    credit_reject_time DATETIME NULL,
    credit_line DECIMAL(18, 2) NULL,
    credit_confirm_amount DECIMAL(18, 2) NULL,
    credit_confirm_time DATETIME NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_flow_credit
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
credit_rows AS (
    SELECT c.*
    FROM ods_product_stg2.jet_lps_lps_flow_credit c
    INNER JOIN base_users b
        ON c.user_no = b.user_no
       AND c.created_time >= b.reg_time
),
status_ranked AS (
    SELECT
        c.user_no,
        c.apply_req_no,
        c.created_time AS comp_time,
        c.credit_status,
        c.appr_finished_time,
        ROW_NUMBER() OVER (
            PARTITION BY c.user_no
            ORDER BY COALESCE(c.updated_time, c.appr_finished_time, c.created_time) DESC
        ) AS rn
    FROM credit_rows c
),
line_ranked AS (
    SELECT
        c.user_no,
        TRY_CAST(TRIM(CAST(c.credit_line AS STRING)) AS DECIMAL(18, 2)) AS credit_line,
        ROW_NUMBER() OVER (
            PARTITION BY c.user_no
            ORDER BY c.updated_time DESC, c.created_time DESC
        ) AS rn
    FROM credit_rows c
),
confirm_ranked AS (
    SELECT
        c.user_no,
        TRY_CAST(TRIM(CAST(c.credit_confirm_amount AS STRING)) AS DECIMAL(18, 2)) AS credit_confirm_amount,
        c.credit_comfirm_time AS credit_confirm_time,
        ROW_NUMBER() OVER (
            PARTITION BY c.user_no
            ORDER BY
                CASE WHEN c.credit_comfirm_time IS NULL THEN 1 ELSE 0 END,
                c.credit_comfirm_time DESC,
                c.updated_time DESC
        ) AS rn
    FROM credit_rows c
),
history AS (
    SELECT
        user_no,
        MAX(CASE WHEN credit_status = 'A' THEN appr_finished_time END) AS credit_pass_time,
        MAX(CASE WHEN credit_status = 'D' THEN appr_finished_time END) AS credit_reject_time
    FROM credit_rows
    GROUP BY user_no
)
SELECT
    s.user_no,
    s.apply_req_no,
    s.comp_time,
    s.credit_status,
    s.appr_finished_time,
    h.credit_pass_time,
    h.credit_reject_time,
    l.credit_line,
    f.credit_confirm_amount,
    f.credit_confirm_time
FROM status_ranked s
INNER JOIN history h ON s.user_no = h.user_no
LEFT JOIN line_ranked l ON s.user_no = l.user_no AND l.rn = 1
LEFT JOIN confirm_ranked f ON s.user_no = f.user_no AND f.rn = 1
WHERE s.rn = 1;

-- 08. ods_product_stg2.jet_lps_lps_user_iban
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_user_iban (
    user_no VARCHAR(64) NOT NULL,
    status VARCHAR(64) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_user_iban
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
ranked AS (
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
)
SELECT user_no, status
FROM ranked
WHERE rn = 1;

-- 09. ods_loancore_stg2.jet_ams_cl_credit_limit
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_credit_limit (
    user_no VARCHAR(64) NOT NULL,
    available_amount DECIMAL(18, 2) NULL,
    frozen_amount DECIMAL(18, 2) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_credit_limit
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
ranked AS (
    SELECT
        l.user_no,
        CASE
            WHEN l.expire_date < CURDATE() THEN CAST(0 AS DECIMAL(18, 2))
            ELSE TRY_CAST(TRIM(CAST(l.available_amount AS STRING)) AS DECIMAL(18, 2))
        END AS available_amount,
        TRY_CAST(TRIM(CAST(l.frozen_amount AS STRING)) AS DECIMAL(18, 2)) AS frozen_amount,
        ROW_NUMBER() OVER (
            PARTITION BY l.user_no
            ORDER BY COALESCE(l.updated_time, l.created_time) DESC
        ) AS rn
    FROM ods_loancore_stg2.jet_ams_cl_credit_limit l
    INNER JOIN base_users b
        ON l.user_no = b.user_no
       AND l.created_time >= b.reg_time
)
SELECT user_no, available_amount, frozen_amount
FROM ranked
WHERE rn = 1;

-- 10. ods_product_stg2.jet_lps_lps_flow_drawdown
-- 同时承接汇总、最新动支审批、首次签约金额三种口径。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_flow_drawdown (
    user_no VARCHAR(64) NOT NULL,
    draw_record_count BIGINT NULL,
    signed_draw_count BIGINT NULL,
    signed_loan_amount DECIMAL(38, 2) NULL,
    loan_risk_time DATETIME NULL,
    loan_sign_time DATETIME NULL,
    appr_finished_time DATETIME NULL,
    credit_status VARCHAR(32) NULL,
    first_sign_amount DECIMAL(18, 2) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_flow_drawdown
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
draw_rows AS (
    SELECT
        d.user_no,
        d.created_time,
        d.updated_time,
        d.contact_sign_time,
        d.appr_finished_time,
        d.credit_status,
        TRY_CAST(TRIM(CAST(d.loan_amount AS STRING)) AS DECIMAL(18, 2)) AS loan_amount
    FROM ods_product_stg2.jet_lps_lps_flow_drawdown d
    INNER JOIN base_users b
        ON d.user_no = b.user_no
       AND d.created_time >= b.reg_time
    WHERE d.del_flag = 0
),
draw_agg AS (
    SELECT
        user_no,
        COUNT(*) AS draw_record_count,
        SUM(CASE WHEN contact_sign_time IS NOT NULL THEN 1 ELSE 0 END) AS signed_draw_count,
        SUM(CASE
            WHEN contact_sign_time IS NOT NULL THEN COALESCE(loan_amount, 0)
            ELSE 0
        END) AS signed_loan_amount,
        MAX(created_time) AS loan_risk_time,
        MAX(contact_sign_time) AS loan_sign_time
    FROM draw_rows
    GROUP BY user_no
),
latest_ranked AS (
    SELECT
        user_no,
        appr_finished_time,
        credit_status,
        ROW_NUMBER() OVER (
            PARTITION BY user_no
            ORDER BY created_time DESC, updated_time DESC
        ) AS rn
    FROM draw_rows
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
)
SELECT
    a.user_no,
    a.draw_record_count,
    a.signed_draw_count,
    a.signed_loan_amount,
    a.loan_risk_time,
    a.loan_sign_time,
    l.appr_finished_time,
    l.credit_status,
    f.loan_amount AS first_sign_amount
FROM draw_agg a
LEFT JOIN latest_ranked l ON a.user_no = l.user_no AND l.rn = 1
LEFT JOIN first_signed_ranked f ON a.user_no = f.user_no AND f.rn = 1;

-- 11. dw_risk.riskpolicy_onboarding_base_yhl
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_risk (
    userno VARCHAR(64) NOT NULL,
    custGroup_new STRING NULL,
    risk_score STRING NULL,
    scoreBackup STRING NULL
) ENGINE=OLAP
UNIQUE KEY(userno)
DISTRIBUTED BY HASH(userno) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_risk
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
ranked AS (
    SELECT
        r.userno,
        r.custGroup_new,
        CAST(r.risk_score AS STRING) AS risk_score,
        CAST(r.scoreBackup AS STRING) AS scoreBackup,
        ROW_NUMBER() OVER (
            PARTITION BY r.userno
            ORDER BY r.date_appl1 DESC
        ) AS rn
    FROM dw_risk.riskpolicy_onboarding_base_yhl r
    INNER JOIN base_users b
        ON r.userno = b.user_no
       AND r.date_appl1 >= b.reg_time
)
SELECT userno, custGroup_new, risk_score, scoreBackup
FROM ranked
WHERE rn = 1;

-- 12. ods_product_stg2.jet_lps_lps_user_income
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_user_income (
    user_no VARCHAR(64) NOT NULL,
    auth_result VARCHAR(64) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_user_income
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
ranked AS (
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
)
SELECT user_no, auth_result
FROM ranked
WHERE rn = 1;

-- 13. ods_product_stg2.jet_lps_lps_ob_main
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_ob (
    user_no VARCHAR(64) NOT NULL,
    flow_status VARCHAR(64) NULL,
    flow_result VARCHAR(64) NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_ob
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
),
ranked AS (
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
)
SELECT user_no, flow_status, flow_result
FROM ranked
WHERE rn = 1;

-- 14. ods_ops_stg2.jet_crm_outbound_call_record（环境一、环境二共用）
-- 仅在存在非空 callback_time 时取最新回调对应的 call_state；有外呼记录但全部 callback_time 为空时，宽表映射为 888。
-- 注意：外呼记录表无 del_flag 列；有效用户过滤用 user 表 del_flag=0；用户无外呼记录时，宽表映射为 999。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_outbound_call (
    user_no VARCHAR(64) NOT NULL,
    latest_callback_time DATETIME NULL,
    call_state INT NULL
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_outbound_call
WITH changed_user_ids AS (
    SELECT DISTINCT user_no
    FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
),
base_users AS (
    SELECT u.user_no
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN changed_user_ids c ON u.user_no = c.user_no
    WHERE u.del_flag = 0
),
outbound_users AS (
    SELECT o.user_no
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN base_users b ON o.user_no = b.user_no
    GROUP BY o.user_no
),
latest_callback_time AS (
    SELECT
        o.user_no,
        MAX(o.callback_time) AS latest_callback_time
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN base_users b ON o.user_no = b.user_no
    WHERE o.callback_time IS NOT NULL
    GROUP BY o.user_no
),
latest_callback_sort_time AS (
    SELECT
        o.user_no,
        t.latest_callback_time,
        MAX(COALESCE(o.updated_time, o.created_time)) AS latest_sort_time
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_time t
        ON o.user_no = t.user_no
       AND o.callback_time = t.latest_callback_time
    GROUP BY o.user_no, t.latest_callback_time
),
latest_callback_id AS (
    SELECT
        o.user_no,
        MAX(o.id) AS latest_id
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_sort_time t
        ON o.user_no = t.user_no
       AND o.callback_time = t.latest_callback_time
       AND COALESCE(o.updated_time, o.created_time) = t.latest_sort_time
    GROUP BY o.user_no
),
latest_callback AS (
    SELECT
        o.user_no,
        o.callback_time,
        o.call_state
    FROM ods_ops_stg2.jet_crm_outbound_call_record o
    INNER JOIN latest_callback_id i
        ON o.user_no = i.user_no
       AND o.id = i.latest_id
)
SELECT
    u.user_no,
    l.callback_time AS latest_callback_time,
    l.call_state
FROM outbound_users u
LEFT JOIN latest_callback l
    ON u.user_no = l.user_no;

-- 15. 仅保留score_credit_apply_all/v1的等级和分数；DWD名称沿用原表，不重建表。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_market_level (
    user_no VARCHAR(64) NOT NULL,
    `score_credit_apply_all_Level_v1` VARCHAR(1024) NULL DEFAULT "" COMMENT "模型score_credit_apply_all的MarketLevel：仅v1有效记录按更新时间、创建时间、id倒序取最新；NULL或空字符串由ETL填-1，不回退旧值",
    `score_credit_apply_all_Score_v1` DECIMAL(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1"
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_market_level
(`user_no`,`score_credit_apply_all_Level_v1`,`score_credit_apply_all_Score_v1`)
WITH base_users AS (
    SELECT DISTINCT user_no FROM dw_product_stg2.stg_product_user_tag_changed_user
    WHERE batch_time>=DATE_SUB(NOW(),INTERVAL 24 HOUR)
),
-- 仅保留score_credit_apply_all/v1；等级与分数各按feature_key取最新，NULL不回退。
market_level_ranked AS (
    SELECT f.user_no,f.feature_key,f.feature_value,
           ROW_NUMBER() OVER (
               PARTITION BY f.user_no,f.feature_key
               ORDER BY COALESCE(f.updated_time,f.created_time) DESC,
                        f.created_time DESC,f.id DESC
           ) AS rn
    FROM ods_market_stg2.jet_mos_mos_user_model_feature f
    INNER JOIN base_users b ON f.user_no=b.user_no
    WHERE f.model_code='score_credit_apply_all'
      AND f.model_version='v1'
      AND f.feature_key IN ('MarketLevel','MarketScore')
      AND f.del_flag=0
),
-- rn=1后每个键只有一条；MAX仅负责将两个feature_key转为两个字段。
market_level_values AS (
    SELECT user_no,
           MAX(CASE WHEN feature_key='MarketLevel' THEN feature_value END) AS level_value,
           MAX(CASE WHEN feature_key='MarketScore' THEN feature_value END) AS score_value
    FROM market_level_ranked WHERE rn=1 GROUP BY user_no
),
market_level_one AS (
    SELECT user_no,
           COALESCE(NULLIF(TRIM(level_value),''),'-1') AS score_credit_apply_all_Level_v1,
           COALESCE(TRY_CAST(NULLIF(TRIM(score_value),'') AS DECIMAL(18,8)),CAST(-1 AS DECIMAL(18,8))) AS score_credit_apply_all_Score_v1
    FROM market_level_values
)
SELECT user_no,score_credit_apply_all_Level_v1,score_credit_apply_all_Score_v1
FROM market_level_one;

-- 16. OB补件：只物化原始状态及内部截止时间，不改动既有ob_start/ob_submit/ob_pass。
-- 前置：源表已同步；首次建表语句亦收录在本环境“执行语句.sql”。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_ob_supplement (
    user_no VARCHAR(64) NOT NULL,
    apply_req_no VARCHAR(128) NULL,
    credit_status VARCHAR(32) NULL,
    supplement_status VARCHAR(16) NULL,
    start_time DATETIME NULL,
    expire_time DATETIME NULL COMMENT '内部截止判断使用，不新增到标签宽表'
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_ob_supplement
WITH base_users AS (
    SELECT u.user_no, u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN (
        SELECT DISTINCT user_no FROM dw_product_stg2.stg_product_user_tag_changed_user
        WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
    ) c ON u.user_no = c.user_no
    WHERE u.del_flag = 0
),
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
)
SELECT user_no, apply_req_no, credit_status, supplement_status, start_time, expire_time
FROM ob_supplement_one;

-- 17. 最新有效combine KYC结果：只替换两个认证结果，不修改KYC历史完成/成功/确认标记。
-- 按记录创建时间、id倒序，最新NULL保留；宽表最终COALESCE为''。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_kyc_latest (
    user_no VARCHAR(64) NOT NULL,
    cert_auth_result VARCHAR(64) NULL COMMENT '最新有效combine记录的证件结果，保留源NULL',
    face_comparison_result VARCHAR(64) NULL COMMENT '最新有效combine记录的人脸结果，保留源NULL'
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

INSERT OVERWRITE TABLE dw_product_stg2.dwd_product_user_tag_kyc_latest
WITH base_users AS (
    SELECT u.user_no
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN (
        SELECT DISTINCT user_no FROM dw_product_stg2.stg_product_user_tag_changed_user
        WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
    ) c ON u.user_no = c.user_no
    WHERE u.del_flag = 0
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
)
SELECT user_no, cert_auth_result, face_comparison_result
FROM kyc_results_latest;
