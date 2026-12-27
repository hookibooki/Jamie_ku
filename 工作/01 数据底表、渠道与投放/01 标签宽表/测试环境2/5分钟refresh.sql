-- Stg2 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 每5分钟执行，只更新随时间变化的分钟字段。
UPDATE dw_product_stg2.dws_product_user_tag_wide AS t
SET
    reg_to_comp_minutes = s.reg_to_comp_minutes,
    reg_to_kyc_minutes = s.reg_to_kyc_minutes,
    kyc_to_comp_minutes = s.kyc_to_comp_minutes,
    credit_to_loan_minutes = s.credit_to_loan_minutes,
    credit_to_loanstart_minutes = s.credit_to_loanstart_minutes,
    confirm_to_loan_start_minutes = s.confirm_to_loan_start_minutes,
    credit_to_loanrisk_minutes = s.credit_to_loanrisk_minutes
FROM (
    WITH target_users AS (
        SELECT
            user_no,
            reg_time
        FROM dw_product_stg2.dws_product_user_tag_wide
        WHERE comp_time IS NULL
           OR kyc_start_time IS NULL
           OR (
                credit_pass_time IS NOT NULL
                AND loan_sign_time IS NULL
           )
           OR (
                credit_pass_time IS NOT NULL
                AND (
                    loan_start_time IS NULL
                    OR loan_risk_time IS NULL
                )
           )
           OR confirm_to_loan_start_minutes IS NOT NULL
    ),

    credit_confirm_one AS (
        SELECT
            c.user_no,
            MAX(c.credit_comfirm_time) AS credit_confirm_time
        FROM ods_product_stg2.jet_lps_lps_flow_credit c
        INNER JOIN target_users u
            ON c.user_no = u.user_no
           AND c.created_time >= u.reg_time
        WHERE c.credit_comfirm_time IS NOT NULL
        GROUP BY c.user_no
    ),

    loan_start_one AS (
        SELECT
            p.user_no,
            MAX(p.start_draw_time) AS loan_start_time_source
        FROM dw_product_stg2.dwd_lps_flow_pre p
        INNER JOIN target_users u
            ON p.user_no = u.user_no
        WHERE p.flow_type = 'LR'
          AND p.start_draw_time IS NOT NULL
        GROUP BY p.user_no
    )

    SELECT
        w.user_no,

        IF(
            w.comp_time IS NULL,
            IF(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            w.reg_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) > 43200,
                43210,
                TRY_CAST(
                    GREATEST(
                        FLOOR(
                            TIMESTAMPDIFF(
                                SECOND,
                                w.reg_time,
                                NOW()
                            ) / 60
                        ),
                        0
                    ) AS BIGINT
                )
            ),
            NULL
        ) AS reg_to_comp_minutes,

        IF(
            w.kyc_start_time IS NULL,
            IF(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            w.reg_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) > 43200,
                43210,
                TRY_CAST(
                    GREATEST(
                        FLOOR(
                            TIMESTAMPDIFF(
                                SECOND,
                                w.reg_time,
                                NOW()
                            ) / 60
                        ),
                        0
                    ) AS INT
                )
            ),
            NULL
        ) AS reg_to_kyc_minutes,

        IF(
            w.kyc_start_time IS NOT NULL
            AND w.comp_time IS NULL,
            IF(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            w.kyc_start_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) > 43200,
                43210,
                TRY_CAST(
                    GREATEST(
                        FLOOR(
                            TIMESTAMPDIFF(
                                SECOND,
                                w.kyc_start_time,
                                NOW()
                            ) / 60
                        ),
                        0
                    ) AS INT
                )
            ),
            NULL
        ) AS kyc_to_comp_minutes,

        IF(
            w.credit_pass_time IS NOT NULL
            AND w.loan_sign_time IS NULL,
            IF(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            w.credit_pass_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) > 43200,
                43210,
                TRY_CAST(
                    GREATEST(
                        FLOOR(
                            TIMESTAMPDIFF(
                                SECOND,
                                w.credit_pass_time,
                                NOW()
                            ) / 60
                        ),
                        0
                    ) AS INT
                )
            ),
            NULL
        ) AS credit_to_loan_minutes,

        IF(
            w.credit_status = 'A'
            AND w.credit_pass_time IS NOT NULL
            AND w.loan_start_time IS NULL,
            IF(
                GREATEST(
                    TIMESTAMPDIFF(
                        MINUTE,
                        w.credit_pass_time,
                        NOW()
                    ),
                    0
                ) > 43200,
                43210,
                GREATEST(
                    TIMESTAMPDIFF(
                        MINUTE,
                        w.credit_pass_time,
                        NOW()
                    ),
                    0
                )
            ),
            NULL
        ) AS credit_to_loanstart_minutes,

        IF(
            cc.credit_confirm_time IS NOT NULL
            AND ls.loan_start_time_source IS NULL,
            TRY_CAST(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            cc.credit_confirm_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) AS BIGINT
            ),
            NULL
        ) AS confirm_to_loan_start_minutes,

        IF(
            w.credit_pass_time IS NOT NULL
            AND w.loan_risk_time IS NULL,
            IF(
                GREATEST(
                    FLOOR(
                        TIMESTAMPDIFF(
                            SECOND,
                            w.credit_pass_time,
                            NOW()
                        ) / 60
                    ),
                    0
                ) > 43200,
                43210,
                TRY_CAST(
                    GREATEST(
                        FLOOR(
                            TIMESTAMPDIFF(
                                SECOND,
                                w.credit_pass_time,
                                NOW()
                            ) / 60
                        ),
                        0
                    ) AS INT
                )
            ),
            NULL
        ) AS credit_to_loanrisk_minutes

    FROM dw_product_stg2.dws_product_user_tag_wide w
    INNER JOIN target_users u
        ON w.user_no = u.user_no
    LEFT JOIN credit_confirm_one cc
        ON w.user_no = cc.user_no
    LEFT JOIN loan_start_one ls
        ON w.user_no = ls.user_no
) s
WHERE t.user_no = s.user_no;

-- OB补件随时间刷新：跨自然日/零点到期，即使源表没有更新也需重新计算。
-- 会话时区必须为Europe/Rome；状态直接保留源值，到期只影响T阶段，不将WAITING自行改为TIMEOUT。
-- 不依赖仅覆盖本批变更用户的DWD；回源核对当前申请，支持删除后清空旧值。
UPDATE dw_product_stg2.dws_product_user_tag_wide AS t
SET ob_supplement_status = s.ob_supplement_status,
    ob_supplement_day = s.ob_supplement_day,
    etl_update_time = NOW()
FROM (
    WITH base_users AS (
        SELECT u.user_no, u.created_time AS reg_time
        FROM ods_product_stg2.jet_ucs_lps_user u
        INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no = w.user_no
        WHERE u.del_flag = 0
          AND (COALESCE(w.ob_supplement_status, '') <> ''
               OR w.ob_supplement_day IS NOT NULL)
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
    SELECT b.user_no,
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
    LEFT JOIN ob_supplement_one os ON b.user_no = os.user_no
) s
WHERE t.user_no = s.user_no
  AND (NOT (t.ob_supplement_status <=> s.ob_supplement_status)
       OR NOT (t.ob_supplement_day <=> s.ob_supplement_day));
