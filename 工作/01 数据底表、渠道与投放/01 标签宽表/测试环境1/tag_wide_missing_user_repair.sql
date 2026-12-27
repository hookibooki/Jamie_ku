-- 环境1版本；基于2026-10-29归档的生产工作流SQL生成，未核实测试海豚定义。
-- 工作流：tag_wide_missing_user_repair
-- 目标库：dw_product；源库：ods_product。
-- 执行前选择环境1对应的数据源连接；本文件不包含建表语句。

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

