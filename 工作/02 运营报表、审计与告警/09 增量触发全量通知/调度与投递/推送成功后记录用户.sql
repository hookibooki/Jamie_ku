-- 放在 HTTP 推送节点之后，记录同一次查询发出的新增用户。
-- notified_at 存储 UTC。
INSERT INTO dw_product.reduce_price_lark_notified_users (notify_target, user_no, notified_at)
SELECT 'prod' AS notify_target,
       CAST(pending.user_no AS VARCHAR(128)) AS user_no,
       UTC_TIMESTAMP() AS notified_at
FROM (
    SELECT DISTINCT decoded.user_no
    FROM (
        SELECT CAST(FROM_BASE64('${new_users_b64}') AS STRING) AS user_ids_json
    ) batch
    LATERAL VIEW EXPLODE_JSON_ARRAY_STRING(
        JSON_PARSE(IF(JSON_LENGTH(batch.user_ids_json) > 0, batch.user_ids_json, 'Missing new_users_b64'))
    ) decoded AS user_no
) pending
LEFT JOIN dw_product.reduce_price_lark_notified_users previous
       ON previous.notify_target = 'prod'
      AND previous.user_no = pending.user_no
WHERE previous.user_no IS NULL;
