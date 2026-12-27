-- 重建模板。将 __CAMPAIGN_DETAIL__ 替换成当前已验过的活动明细表。
-- 粒度为参与业务日。不在同一窗口的未参与发送记录不会归入某个参与日。
-- 签约人数沿用明细的签约定义。若业务额外指定同日或参与后归因，再新增明确的条件。
SELECT
    DATE(participated_time) AS participation_date,
    COUNT(DISTINCT CASE WHEN send_time IS NOT NULL THEN user_no END) AS sent_participants,
    COUNT(DISTINCT user_no) AS participants,
    COUNT(DISTINCT CASE WHEN contact_sign_time IS NOT NULL THEN user_no END) AS signed_participants
FROM __CAMPAIGN_DETAIL__
WHERE participated_time >= '__START_INCLUSIVE__'
  AND participated_time < '__END_EXCLUSIVE__'
GROUP BY DATE(participated_time)
ORDER BY participation_date DESC;
