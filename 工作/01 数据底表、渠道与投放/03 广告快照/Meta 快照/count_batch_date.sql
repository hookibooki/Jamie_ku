-- 仅 USER 行代表昨日批次已按新双行结构完整生成。
-- 这样旧版 COMBINED 数据不会误走“只刷新广告”分支。
SELECT CASE WHEN COUNT(1) > 0 THEN 1 ELSE 0 END AS yes_num
FROM dws_market_meta_ad_user_day
WHERE batch_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
  AND row_type = 'USER';

