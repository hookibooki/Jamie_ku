-- insert_meta_ad_user_day 节点的前置SQL：首次生成时清理昨日整个批次。
DELETE FROM dws_market_meta_ad_user_day
WHERE batch_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY);

