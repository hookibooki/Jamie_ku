-- 只读核对：建表并完成一次全量覆盖写入后执行。
-- 首次装载期间暂停相邻覆盖任务，且源数据快照一致时，行数差应为0。
-- 源表持续写入时，小幅差异可能来自调度完成后新增的数据。
SELECT
    s.row_count AS `ODS来源行数`,
    d.row_count AS `明细表行数`,
    s.row_count - d.row_count AS `行数差`
FROM (
    SELECT COUNT(*) AS row_count
    FROM ods_product.jet_lps_lps_web_source
) s
CROSS JOIN (
    SELECT COUNT(*) AS row_count
    FROM dw_product.dwd_lps_web_source_detail
) d;
