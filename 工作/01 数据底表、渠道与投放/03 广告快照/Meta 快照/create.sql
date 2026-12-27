-- ==============================================================================
-- 表名：dws_market_meta_ad_user_day
-- 业务：Meta广告渠道每日全局同期群快照，留存每日定格全量投放+用户转化截面
-- 调度说明：首次生成 batch 时写入 ADS/USER 双行；同一 batch 重跑时只刷新 ADS 行，冻结用户转化快照
-- 存放目录：marketing/snapshot
-- ==============================================================================

-- 1、建表DDL
CREATE TABLE `dws_market_meta_ad_user_day` (
  `batch_date` date NULL COMMENT "快照业务日（= CURRENT_DATE() - 1，表示昨日末状态）",
  `cohort_age` int NULL COMMENT "batch_date - stat_date，范围0..30",
  `stat_date` date NULL COMMENT "业务统计日；用户指标对应注册日期",
  `row_type` varchar(10) NOT NULL DEFAULT "COMBINED" COMMENT "数据行类型：ADS广告指标、USER用户指标；COMBINED为改造前历史数据",
  `ad_id` text NULL,
  `ad_name` text NULL,
  `asset_id` text NULL,
  `account_id` text NULL,
  `account_name` text NULL,
  `campaign_id` text NULL,
  `campaign_name` text NULL,
  `cost_eur` decimal(18,9) NULL,
  `ad_click_count` bigint NULL,
  `app_activate_cnt` bigint NULL,
  `reg_cnt` bigint NULL,
  `credit_complete_user_cnt` bigint NULL,
  `red_hit_user_cnt` bigint NULL,
  `credit_pass_user_cnt` bigint NULL,
  `draw_start_user_cnt` bigint NULL,
  `draw_done_user_cnt` bigint NULL,
  `draw_pass_user_cnt` bigint NULL,
  `credit_line_sum` decimal(18,2) NULL,
  `total_loan_amt` decimal(18,2) NULL,
  `credit_loan_amt` decimal(18,2) NULL,
  `sum_loan_sign_amt` decimal(18,2) NULL,
  `rating_a_user_cnt` bigint NULL,
  `rating_b_user_cnt` bigint NULL,
  `rating_c_user_cnt` bigint NULL,
  `rating_d_user_cnt` bigint NULL,
  `score_700_cnt` bigint NULL,
  `score_640_700_cnt` bigint NULL,
  `material_type` text NULL COMMENT "素材类型 VIDEO视频 / PICTURE图片",
  `bid_type` text NULL COMMENT "广告竞价类型 CC / LC",
  `impressions` bigint NULL COMMENT "广告曝光量"
) ENGINE=OLAP
DUPLICATE KEY(`batch_date`, `cohort_age`, `stat_date`)
COMMENT 'meta广告用户分群全局快照表'
DISTRIBUTED BY HASH(`ad_id`) BUCKETS 32
PROPERTIES (
"replication_allocation" = "tag.location.default: 3",
"min_load_replica_num" = "-1",
"is_being_synced" = "false",
"storage_medium" = "hdd",
"storage_format" = "V2",
"inverted_index_storage_format" = "V3",
"light_schema_change" = "true",
"disable_auto_compaction" = "false",
"enable_single_replica_compaction" = "false",
"group_commit_interval_ms" = "10000",
"group_commit_data_bytes" = "134217728"
);

