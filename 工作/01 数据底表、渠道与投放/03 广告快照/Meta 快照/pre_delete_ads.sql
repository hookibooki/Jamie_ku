-- fill_meta_ads_daily 节点的前置SQL：重跑时只清理昨日 ADS 行。
DELETE FROM dws_market_meta_ad_user_day
WHERE batch_date = DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY)
  AND row_type = 'ADS';

