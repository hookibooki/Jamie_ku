-- 来源：DolphinScheduler 当前工作流定义（2026-10-29读取）。
-- 工作流：tag_wide_missing_user_repair；工作流版本：4
-- 节点：enqueue_missing_users；节点版本：3；节点code：187606828722241
-- 原样归档节点SQL；不包含建表语句，不改变线上调度。

INSERT INTO dw_product.stg_product_user_tag_changed_user
(
    user_no,
    batch_time
)
SELECT
    u.user_no,
    NOW() AS batch_time
FROM ods_product.jet_ucs_lps_user u
LEFT JOIN dw_product.dws_product_user_tag_wide w
    ON u.user_no = w.user_no
LEFT JOIN (
    SELECT DISTINCT user_no
    FROM dw_product.stg_product_user_tag_changed_user
    WHERE batch_time >= DATE_SUB(NOW(), INTERVAL 24 HOUR)
) s
    ON u.user_no = s.user_no
WHERE u.del_flag = 0
  AND w.user_no IS NULL
  AND s.user_no IS NULL;

