WITH list_entries AS (
    SELECT user_no, original_price, adjust_price, adjust_price_expire_date, 20261111 AS batch_date
    FROM dw_risk.reduce_price_list_20261111
    UNION ALL
    SELECT user_no, original_price, adjust_price, adjust_price_expire_date, 20261120 AS batch_date
    FROM dw_risk.reduce_price_list_20261120
),
ranked_entries AS (
    SELECT user_no, original_price, adjust_price, adjust_price_expire_date,
           ROW_NUMBER() OVER (
               PARTITION BY user_no
               ORDER BY batch_date DESC, adjust_price_expire_date DESC, original_price DESC, adjust_price DESC
           ) AS entry_rank
    FROM list_entries
    WHERE user_no IS NOT NULL AND user_no <> ''
),
success_loans AS (
    SELECT d.user_no,
           d.id AS drawdown_id,
           d.contact_sign_time AS sign_time,
           d.loan_amount AS sign_amount,
           u.original_price,
           u.adjust_price,
           u.adjust_price_expire_date
    FROM ranked_entries u
    JOIN dw_product.jet_lps_lps_flow_drawdown d ON d.user_no = u.user_no
    WHERE u.entry_rank = 1
      AND d.del_flag = 0
      AND d.drawdown_result = '02'
      AND d.loan_actual_time IS NOT NULL
      AND d.contact_sign_time IS NOT NULL
      AND d.loan_amount IS NOT NULL
),
new_users AS (
    SELECT DISTINCT loans.user_no
    FROM success_loans loans
    LEFT JOIN dw_product.reduce_price_lark_notified_users sent
           ON sent.notify_target = 'prod'
          AND sent.user_no = loans.user_no
    WHERE sent.user_no IS NULL
),
pending AS (
    SELECT COUNT(*) AS new_user_count,
           TO_BASE64(CONCAT(
               '[',
               COALESCE(GROUP_CONCAT(JSON_QUOTE(user_no), ',' ORDER BY user_no), ''),
               ']'
           )) AS new_users_b64
    FROM new_users
),
table_rows AS (
    SELECT COUNT(*) AS loan_count,
           CONCAT(
               '[',
               COALESCE(GROUP_CONCAT(
                   CAST(JSON_OBJECT(
                       'user_no', user_no,
                       'sign_time', DATE_FORMAT(sign_time, '%Y-%m-%d %H:%i:%s'),
                       'sign_amount', CAST(sign_amount AS STRING),
                       'original_price', COALESCE(original_price, ''),
                       'adjust_price', COALESCE(adjust_price, ''),
                       'adjust_price_expire_date', COALESCE(DATE_FORMAT(adjust_price_expire_date, '%Y-%m-%d'), '')
                   ) AS STRING),
                   ',' ORDER BY sign_time DESC, user_no, drawdown_id
               ), ''),
               ']'
           ) AS rows_json
    FROM success_loans
),
card AS (
    SELECT JSON_OBJECT(
               'schema', '2.0',
               'header', JSON_OBJECT(
                   'template', 'blue',
                   'title', JSON_OBJECT(
                       'tag', 'plain_text',
                       'content', CONCAT('降价名单放款明细 · ', loan_count, ' 笔')
                   )
               ),
               'body', JSON_OBJECT(
                   'elements', JSON_PARSE(
                       CASE WHEN loan_count = 0
                            THEN '[{"tag":"markdown","content":"当前没有符合条件的放款记录。"}]'
                            ELSE CONCAT(
                                '[{"tag":"table","page_size":10,',
                                '"header_style":{"background_style":"grey","bold":true},',
                                '"columns":[',
                                '{"name":"user_no","display_name":"user_no","data_type":"text"},',
                                '{"name":"sign_time","display_name":"签约时间","data_type":"text"},',
                                '{"name":"sign_amount","display_name":"签约金额（EUR）","data_type":"text","horizontal_align":"right"},',
                                '{"name":"original_price","display_name":"原定价","data_type":"text"},',
                                '{"name":"adjust_price","display_name":"调整后定价","data_type":"text"},',
                                '{"name":"adjust_price_expire_date","display_name":"调价到期日","data_type":"text"}',
                                '],"rows":', rows_json, '}]'
                            )
                       END
                   )
               )
           ) AS card_json,
           loan_count
    FROM table_rows
),
escaped AS (
    SELECT JSON_QUOTE(CAST(card_json AS STRING)) AS quoted_card,
           loan_count
    FROM card
)
SELECT SUBSTRING(quoted_card, 2, CHAR_LENGTH(quoted_card) - 2) AS lark_card_json,
       pending.new_user_count,
       pending.new_users_b64
FROM escaped
CROSS JOIN pending;
