-- Stg3 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg3，加工结果写入 dw_*_stg3；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 建议每天凌晨执行一次。
-- 直接 UPDATE 天数字段，不依赖 Doris 部分列 INSERT 的会话开关。
UPDATE dw_product_stg3.dws_product_user_tag_wide
SET
    reg_to_comp_day = IF(
        comp_time IS NULL,
        GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, reg_time, NOW()) / 86400), 0),
        NULL
    ),
    reg_to_now_days = TRY_CAST(
        GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, reg_time, NOW()) / 86400), 0) AS INT
    ),
    kyc_to_now_days = IF(
        kyc_start_time IS NOT NULL,
        TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, kyc_start_time, NOW()) / 86400), 0) AS INT),
        NULL
    ),
    credit_pass_days = IF(
        credit_pass_time IS NOT NULL,
        TRY_CAST(GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, credit_pass_time, NOW()) / 86400), 0) AS INT),
        NULL
    ),
    credit_to_loanstart_day = IF(
        credit_pass_time IS NOT NULL AND loan_start_time IS NULL,
        GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, credit_pass_time, NOW()) / 86400), 0),
        NULL
    ),
    confirm_to_loan_start_day = IF(
        confirm_to_loan_start_minutes IS NOT NULL,
        TRY_CAST(FLOOR(confirm_to_loan_start_minutes / 1440) AS BIGINT),
        NULL
    ),
    credit_to_sign_day = IF(
        credit_status = 'A'
        AND credit_pass_time IS NOT NULL
        AND loan_sign_time IS NULL,
        GREATEST(FLOOR(TIMESTAMPDIFF(SECOND, credit_pass_time, NOW()) / 86400), 0),
        NULL
    ),
    etl_update_time = NOW();
