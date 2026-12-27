-- 只读校验：替换生产清洗节点、执行 INSERT OVERWRITE 成功后运行。
-- 同设备多个注册用户分别保留记录，因此设备重复数不再能用于判断错误。
-- 在源数据快照一致的前提下，以下三项归属差异计数应均为0。
WITH ranked_source AS (
    SELECT
        w.id,
        w.inner_device_id,
        COALESCE(u.user_no, w.user_no) AS user_no,
        ROW_NUMBER() OVER (
            PARTITION BY w.inner_device_id, u.user_no
            ORDER BY w.created_time DESC, w.id DESC
        ) AS rn
    FROM ods_product.jet_lps_lps_web_source w
    LEFT JOIN ods_product.jet_ucs_lps_user u
        ON w.inner_device_id = u.inner_device_id
    WHERE w.inner_device_id IS NOT NULL
      AND w.inner_device_id <> ''
      AND (u.user_no IS NULL OR w.created_time < u.created_time)
),
expected AS (
    SELECT id, inner_device_id, user_no
    FROM ranked_source
    WHERE rn = 1
),
actual AS (
    SELECT id, inner_device_id, user_no, COUNT(*) AS row_count
    FROM dw_product.dwd_lps_web_source
    GROUP BY id, inner_device_id, user_no
)
SELECT
    COALESCE(SUM(CASE WHEN a.row_count IS NULL THEN 1 ELSE 0 END), 0)
        AS `缺失归属行数`,
    COALESCE(SUM(CASE WHEN e.id IS NULL THEN a.row_count ELSE 0 END), 0)
        AS `多余或错误来源行数`,
    COALESCE(SUM(CASE WHEN e.id IS NOT NULL AND a.row_count > 1
                     THEN a.row_count - 1 ELSE 0 END), 0)
        AS `重复归属多出行数`
FROM expected e
FULL OUTER JOIN actual a
    ON e.id = a.id
   AND e.inner_device_id = a.inner_device_id
   AND e.user_no <=> a.user_no;
