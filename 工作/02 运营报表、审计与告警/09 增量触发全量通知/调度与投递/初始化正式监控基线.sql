-- 用已确认收到的测试实例 559159 建立正式监控的初始比较基线。
-- notified_at 存储 UTC。这里只回填状态，不调用 Webhook。
INSERT INTO dw_product.reduce_price_lark_notified_users (notify_target, user_no, notified_at)
SELECT 'prod' AS notify_target,
       baseline.user_no,
       CAST('2026-11-24 08:39:54' AS DATETIME) AS notified_at
FROM (
    SELECT u.user_no, COUNT(*) OVER () AS matched_users
    FROM (
        SELECT user_no FROM dw_risk.reduce_price_list_20261111
        UNION
        SELECT user_no FROM dw_risk.reduce_price_list_20261120
    ) u
    WHERE SHA2(CONCAT('559159:', u.user_no), 256) IN (
        '27fd1c97d99ced3133a60b45605fdfdba00a86942640914b834b5f7fab690247',
        '2ce61992a06f90aff5a6fd791779ccd4edda087e44ee236e326dbf9ee8258e74',
        'c76d7b24fb8f5304b7e92cf9aac29b52b908f2f692b6e09b13388fcc71fd966f',
        'e84c475edfd7ada7e11c4f3567d9466d35eadc1c5915567fa002d56200e388b6'
    )
) baseline
LEFT JOIN dw_product.reduce_price_lark_notified_users delivered
       ON delivered.notify_target = 'prod'
      AND delivered.user_no = baseline.user_no
WHERE baseline.matched_users = 4
  AND delivered.user_no IS NULL;
