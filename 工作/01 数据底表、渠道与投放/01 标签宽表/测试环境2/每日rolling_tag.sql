-- Stg2 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 建议每天凌晨执行一次。
-- 直接 UPDATE 近7/15天 APP 打开次数，不依赖 Doris 部分列 INSERT 的会话开关。
UPDATE dw_product_stg2.dws_product_user_tag_wide AS t
SET
    app_open_cnt_7d = s.app_open_cnt_7d,
    app_open_cnt_15d = s.app_open_cnt_15d,
    etl_update_time = NOW()
FROM (
    WITH
    current_nonzero_users AS (
        SELECT user_no
        FROM dw_product_stg2.dws_product_user_tag_wide
        WHERE COALESCE(app_open_cnt_7d, 0) > 0
           OR COALESCE(app_open_cnt_15d, 0) > 0
    ),
    recent_events AS (
        SELECT
            e.user_no,
            CAST(
                FROM_UNIXTIME(
                    TRY_CAST(TRIM(CAST(e.event_timestamp AS STRING)) AS BIGINT) / 1000
                ) AS DATETIME
            ) AS event_time
        FROM ods_product_stg2.jet_lps_lps_report_event e
        WHERE (
                e.report_event_name LIKE '%A_app_launch%'
             OR e.report_event_name LIKE '%A_app_foreground%'
        )
          AND e.user_no IS NOT NULL
          AND TRIM(e.user_no) <> ''
          AND e.created_time >= DATE_SUB(NOW(), INTERVAL 16 DAY)
          AND TRIM(CAST(e.event_timestamp AS STRING)) REGEXP '^[0-9]{13}$'
    ),
    affected_users AS (
        SELECT user_no FROM current_nonzero_users
        UNION
        SELECT DISTINCT user_no FROM recent_events
    ),
    event_counts AS (
        SELECT
            user_no,
            SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 7 DAY), 1, 0)) AS app_open_cnt_7d,
            SUM(IF(event_time >= DATE_SUB(NOW(), INTERVAL 15 DAY), 1, 0)) AS app_open_cnt_15d
        FROM recent_events
        GROUP BY user_no
    )
    SELECT
        a.user_no,
        COALESCE(c.app_open_cnt_7d, 0) AS app_open_cnt_7d,
        COALESCE(c.app_open_cnt_15d, 0) AS app_open_cnt_15d
    FROM affected_users a
    LEFT JOIN event_counts c
        ON a.user_no = c.user_no
) s
WHERE t.user_no = s.user_no;
