-- Stg3 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg3，加工结果写入 dw_*_stg3；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 每5分钟执行，只更新随时间变化的分钟字段。
UPDATE dw_product_stg3.dws_product_user_tag_wide AS t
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
        FROM dw_product_stg3.dws_product_user_tag_wide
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
        FROM ods_product_stg3.jet_lps_lps_flow_credit c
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
        FROM dw_product_stg3.dwd_lps_flow_pre p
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

    FROM dw_product_stg3.dws_product_user_tag_wide w
    INNER JOIN target_users u
        ON w.user_no = u.user_no
    LEFT JOIN credit_confirm_one cc
        ON w.user_no = cc.user_no
    LEFT JOIN loan_start_one ls
        ON w.user_no = ls.user_no
) s
WHERE t.user_no = s.user_no;
