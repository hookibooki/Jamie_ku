-- 目标表：dw_ops.dwd_crm_campaign_drawdown_detail
-- 数据粒度：最新标签用户 × 活动发送记录 × 已签约动支记录。
-- 注意：重复执行 INSERT INTO 会重复写入；生产全量重跑前应按调度规范清理目标表。

CREATE TABLE IF NOT EXISTS dw_ops.dwd_crm_campaign_drawdown_detail
(
    user_no              VARCHAR(256)  NOT NULL COMMENT '用户编号',
    tag_code             VARCHAR(32)   NOT NULL COMMENT 'CRM标签编码',
    tag_name             VARCHAR(64)   NOT NULL COMMENT 'CRM标签名称',
    send_time            DATETIME      NULL COMMENT '活动发送时间',
    participated_time    DATETIME      NULL COMMENT '活动参与时间',
    loan_amount          DECIMAL(10,2) NULL COMMENT '签约动支金额',
    contact_sign_time    DATETIME      NULL COMMENT '合同签署时间（源表历史字段名）',
    contact_num          BIGINT        NOT NULL COMMENT '用户累计签约笔数'
)
ENGINE = OLAP
DUPLICATE KEY(user_no, tag_code, send_time)
COMMENT 'CRM活动用户动支签约明细'
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES
(
    "replication_allocation" = "tag.location.default: 3",
    "light_schema_change" = "true"
);

INSERT INTO dw_ops.dwd_crm_campaign_drawdown_detail
(
    user_no,
    tag_code,
    tag_name,
    send_time,
    participated_time,
    loan_amount,
    contact_sign_time,
    contact_num
)
WITH tag_ranked AS
(
    SELECT
        t.user_no,
        t.tag_code,
        ROW_NUMBER() OVER
        (
            PARTITION BY t.user_no
            ORDER BY
                t.assigned_time DESC,
                COALESCE(t.updated_time, t.created_time) DESC,
                t.id DESC
        ) AS rn
    FROM ods_ops.jet_crm_user_tag_assignment t
),
latest_tag AS
(
    -- 先取用户在全部标签中的最新记录，再筛选本报表需要的标签。
    SELECT
        user_no,
        tag_code
    FROM tag_ranked
    WHERE rn = 1
      AND tag_code IN
      (
          'MKT_CTRL_B',
          'MKT_CTRL_A',
          'MKT_AUTH_C',
          'MKT_AUTH_B',
          'MKT_AUTH_A'
      )
),
campaign_participation AS
(
    SELECT
        p.user_no,
        p.tag_code,
        p.send_time,
        p.participated_time
    FROM ods_ops.jet_crm_campaign_participation p
    WHERE p.tag_code IN
    (
        'MKT_CTRL_B',
        'MKT_CTRL_A',
        'MKT_AUTH_C',
        'MKT_AUTH_B',
        'MKT_AUTH_A'
    )
),
signed_drawdown AS
(
    SELECT
        d.user_no,
        d.loan_amount,
        d.contact_sign_time,
        COUNT(d.contact_sign_time) OVER
        (
            PARTITION BY d.user_no
        ) AS contact_num
    FROM ods_product.jet_lps_lps_flow_drawdown d
    WHERE d.del_flag = 0
      AND d.contact_sign_time IS NOT NULL
)
SELECT
    t.user_no,
    t.tag_code,
    CASE t.tag_code
        WHEN 'MKT_CTRL_B' THEN '无营-无电'
        WHEN 'MKT_CTRL_A' THEN '无营-有电'
        WHEN 'MKT_AUTH_C' THEN '有营-有活-高频'
        WHEN 'MKT_AUTH_B' THEN '有营-有活-中频'
        WHEN 'MKT_AUTH_A' THEN '有营-有活-低频'
    END AS tag_name,
    p.send_time,
    p.participated_time,
    d.loan_amount,
    d.contact_sign_time,
    COALESCE(d.contact_num, 0) AS contact_num
FROM latest_tag t
LEFT JOIN campaign_participation p
    ON p.user_no = t.user_no
   AND p.tag_code = t.tag_code
LEFT JOIN signed_drawdown d
    ON d.user_no = t.user_no
;
