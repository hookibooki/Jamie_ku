-- One row per Compass user; successful approvals from 1 January 2026 onwards.
-- Include successful disbursements within three calendar months of approval (inclusive).
-- Show up to three disbursements in chronological order; unfilled slots remain NULL.
-- User UR113698955390570496 is explicitly excluded as requested.
-- Remaining credit = accepted credit limit minus all successful disbursements in the three-month window.
-- This is a calculated remainder, not an accounting balance or proof of drawable credit.
-- For approvals less than three months old, only disbursements recorded so far are included.
-- Run with an account authorized to alter this view.
ALTER VIEW dw_product.view_compass_credit_drawdown_audit
(
    user_no COMMENT 'Internal user identifier',
    compass_user_no COMMENT 'Compass customer identifier',
    credit_application_id COMMENT 'Credit application associated with the first eligible disbursement',
    credit_limit_id COMMENT 'Credit limit associated with the first eligible disbursement',
    approved_credit_limit COMMENT 'Approved credit limit in EUR',
    credit_approved_at COMMENT 'Credit approval completion time',
    accepted_credit_limit COMMENT 'Credit limit accepted by the customer in EUR',
    credit_accepted_at COMMENT 'Customer credit acceptance time',
    disbursed_amount_1 COMMENT 'First eligible successful disbursement amount in EUR',
    disbursed_at_1 COMMENT 'First eligible successful disbursement time',
    disbursed_amount_2 COMMENT 'Second eligible successful disbursement amount in EUR; NULL if absent',
    disbursed_at_2 COMMENT 'Second eligible successful disbursement time; NULL if absent',
    disbursed_amount_3 COMMENT 'Third eligible successful disbursement amount in EUR; NULL if absent',
    disbursed_at_3 COMMENT 'Third eligible successful disbursement time; NULL if absent',
    remaining_credit_after_3_months COMMENT 'Accepted credit limit minus successful disbursements within three calendar months of approval in EUR; excludes later disbursements; not the current available balance',
    case_category COMMENT 'Calculated three-month remainder only: zero or positive; existing labels retained regardless of drawdown count; otherwise NULL'
)
AS
WITH user_ext_ranked AS (
    SELECT e.user_no, e.compass_user_no,
           ROW_NUMBER() OVER (
               PARTITION BY e.user_no
               ORDER BY e.updated_time DESC, e.created_time DESC, e.id DESC
           ) AS rn
    FROM ods_product.jet_ucs_lps_user_ext e
    WHERE e.del_flag = 0
), compass_users AS (
    -- Exclude NULL, empty and whitespace-only Compass customer identifiers.
    SELECT user_no, compass_user_no
    FROM user_ext_ranked
    WHERE rn = 1
      AND compass_user_no IS NOT NULL
      AND TRIM(compass_user_no) <> ''
      -- Explicitly excluded from the audit population as requested.
      AND user_no <> 'UR113698955390570496'
), credit_ranked AS (
    -- Successful approvals from 1 January 2026; retain one record per application.
    SELECT c.user_no, c.apply_req_no, c.credit_line,
           c.appr_finished_time,
           c.credit_confirm_amount, c.credit_comfirm_time,
           ROW_NUMBER() OVER (
               PARTITION BY c.user_no, c.apply_req_no
               ORDER BY c.updated_time DESC, c.id DESC
           ) AS rn
    FROM ods_product.jet_lps_lps_flow_credit c
    WHERE c.del_flag = 0
      AND c.credit_status = 'A'
      AND c.appr_finished_time >= '2026-01-01 00:00:00'
      AND c.appr_finished_time <= NOW()
), drawdown_ranked AS (
    -- Keep every distinct successful EUR disbursement, not just one per user.
    -- Deduplicate by user_no + loan_req_no; result code 02 means successful.
    SELECT d.user_no, d.apply_req_no, d.credit_limit_no,
           d.loan_req_no, d.loan_amount, d.loan_actual_time,
           ROW_NUMBER() OVER (
               PARTITION BY d.user_no, d.loan_req_no
               ORDER BY d.updated_time DESC, d.id DESC
           ) AS rn
    FROM ods_product.jet_lps_lps_flow_drawdown d
    WHERE d.del_flag = 0
      AND d.drawdown_result = '02'
      AND d.currency = 'EUR'
      AND d.loan_actual_time >= '2026-01-01 00:00:00'
      AND d.loan_actual_time <= NOW()
), credit_limit_mapping AS (
    -- Infer an approval only when user_no + credit_limit_no maps to exactly one
    -- matched approval application within the selected source records.
    -- MIN selects that sole application; HAVING rejects ambiguous mappings.
    SELECT d.user_no, d.credit_limit_no,
           MIN(c.apply_req_no) AS apply_req_no
    FROM drawdown_ranked d
    LEFT JOIN credit_ranked c
      ON c.user_no = d.user_no
     AND c.apply_req_no = d.apply_req_no
     AND c.rn = 1
    WHERE d.rn = 1
      AND d.credit_limit_no IS NOT NULL
      AND TRIM(d.credit_limit_no) <> ''
      AND c.apply_req_no IS NOT NULL
    GROUP BY d.user_no, d.credit_limit_no
    HAVING COUNT(DISTINCT c.apply_req_no) = 1
), drawdown_resolved AS (
    -- Some subsequent disbursements have no apply_req_no.
    -- Preserve an existing application number; otherwise use the unique mapping.
    -- Missing or ambiguous mappings remain unresolved and are not guessed.
    SELECT d.user_no, d.credit_limit_no, d.loan_req_no,
           d.loan_amount, d.loan_actual_time, d.rn,
           COALESCE(NULLIF(TRIM(d.apply_req_no), ''), m.apply_req_no)
               AS credit_apply_req_no
    FROM drawdown_ranked d
    LEFT JOIN credit_limit_mapping m
      ON m.user_no = d.user_no
     AND m.credit_limit_no = d.credit_limit_no
    WHERE d.rn = 1
), eligible_details AS (
    -- Start from Compass users and retain each qualifying disbursement separately.
    SELECT u.user_no, u.compass_user_no,
           c.apply_req_no, c.credit_line, c.appr_finished_time,
           c.credit_confirm_amount, c.credit_comfirm_time,
           d.credit_limit_no, d.loan_req_no, d.loan_amount, d.loan_actual_time
    FROM compass_users u
    LEFT JOIN credit_ranked c
      ON c.user_no = u.user_no
     AND c.rn = 1
    LEFT JOIN drawdown_resolved d
      ON d.user_no = c.user_no
     AND d.credit_apply_req_no = c.apply_req_no
     AND d.rn = 1
     -- Inclusive window: approval time through exactly three calendar months later.
     AND d.loan_actual_time >= c.appr_finished_time
     AND d.loan_actual_time <= DATE_ADD(c.appr_finished_time, INTERVAL 3 MONTH)
    -- Require a matched successful approval and a disbursement inside the window.
    WHERE c.apply_req_no IS NOT NULL
      AND d.loan_req_no IS NOT NULL
),
ordered_disbursements AS (
    -- Order each user's eligible disbursements chronologically.
    SELECT b.user_no, b.compass_user_no, b.apply_req_no, b.credit_limit_no,
           b.credit_line, b.appr_finished_time,
           b.credit_confirm_amount, b.credit_comfirm_time,
           b.loan_amount, b.loan_actual_time, b.loan_req_no,
           ROW_NUMBER() OVER (
               PARTITION BY b.user_no
               ORDER BY b.loan_actual_time, b.loan_req_no
           ) AS disbursement_number
    FROM eligible_details b
),
user_summary AS (
    -- One row per user. All approval fields come from the same first disbursement.
    -- The current validated population has one eligible approval per user.
    -- CASE has no ELSE: missing second or third disbursements remain NULL.
    SELECT
        user_no,
        MAX(compass_user_no) AS compass_user_no,
        MAX(CASE WHEN disbursement_number = 1 THEN apply_req_no END) AS credit_application_id,
        MAX(CASE WHEN disbursement_number = 1 THEN credit_limit_no END) AS credit_limit_id,
        MAX(CASE WHEN disbursement_number = 1 THEN credit_line END) AS approved_credit_limit,
        MAX(CASE WHEN disbursement_number = 1 THEN appr_finished_time END) AS credit_approved_at,
        MAX(CASE WHEN disbursement_number = 1 THEN credit_confirm_amount END) AS accepted_credit_limit,
        MAX(CASE WHEN disbursement_number = 1 THEN credit_comfirm_time END) AS credit_accepted_at,
        MAX(CASE WHEN disbursement_number = 1 THEN loan_amount END) AS disbursed_amount_1,
        MAX(CASE WHEN disbursement_number = 1 THEN loan_actual_time END) AS disbursed_at_1,
        MAX(CASE WHEN disbursement_number = 2 THEN loan_amount END) AS disbursed_amount_2,
        MAX(CASE WHEN disbursement_number = 2 THEN loan_actual_time END) AS disbursed_at_2,
        MAX(CASE WHEN disbursement_number = 3 THEN loan_amount END) AS disbursed_amount_3,
        MAX(CASE WHEN disbursement_number = 3 THEN loan_actual_time END) AS disbursed_at_3,
        -- Sum every eligible disbursement; do not subtract disbursements outside the window.
        SUM(loan_amount) AS total_disbursed_within_3_months
    FROM ordered_disbursements
    GROUP BY user_no
)
SELECT
    p.user_no,
    p.compass_user_no,
    p.credit_application_id,
    p.credit_limit_id,
    p.approved_credit_limit,
    p.credit_approved_at,
    p.accepted_credit_limit,
    p.credit_accepted_at,
    p.disbursed_amount_1,
    p.disbursed_at_1,
    p.disbursed_amount_2,
    p.disbursed_at_2,
    p.disbursed_amount_3,
    p.disbursed_at_3,
    p.accepted_credit_limit - p.total_disbursed_within_3_months
        AS remaining_credit_after_3_months,
    -- Classification depends only on the calculated three-month remainder.
    -- Existing labels are retained; no drawdown-count or eligibility test is applied.
    -- Missing or negative balances remain unclassified.
    CASE
        WHEN p.accepted_credit_limit - p.total_disbursed_within_3_months = 0 THEN 'Fully disbursed in multiple steps'
        WHEN p.accepted_credit_limit - p.total_disbursed_within_3_months > 0 THEN 'Partially disbursed with residual available credit'
    END AS case_category
FROM user_summary p;
