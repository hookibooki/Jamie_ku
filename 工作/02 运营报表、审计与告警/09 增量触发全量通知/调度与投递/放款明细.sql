WITH users AS (
    SELECT user_no FROM dw_risk.reduce_price_list_20261111
    UNION
    SELECT user_no FROM dw_risk.reduce_price_list_20261120
),
success_loans AS (
    SELECT d.user_no,
           d.id AS drawdown_id,
           d.contact_sign_time AS sign_time,
           d.loan_amount AS sign_amount
    FROM users u
    JOIN dw_product.jet_lps_lps_flow_drawdown d ON d.user_no = u.user_no
    WHERE d.del_flag = 0
      AND d.drawdown_result = '02'
      AND d.loan_actual_time IS NOT NULL
      AND d.contact_sign_time IS NOT NULL
      AND d.loan_amount IS NOT NULL
)
SELECT TO_BASE64(CONCAT(
           '[',
           COALESCE(GROUP_CONCAT(
               CAST(JSON_OBJECT(
                   'user_no', user_no,
                   'sign_time', DATE_FORMAT(sign_time, '%Y-%m-%d %H:%i:%s'),
                   'sign_amount', CAST(sign_amount AS STRING)
               ) AS STRING),
               ',' ORDER BY sign_time DESC, user_no, drawdown_id
           ), ''),
           ']'
       )) AS loan_rows_b64
FROM success_loans;
