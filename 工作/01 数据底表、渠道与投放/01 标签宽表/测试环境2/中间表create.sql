-- Stg2 测试环境：标签宽表建表及调度语句
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2。

-- 5 分钟增量任务使用的变更用户中间表。
-- 当前测试环境仅有 1 个 BE，因此使用单副本。
CREATE TABLE IF NOT EXISTS `dw_product_stg2`.`stg_product_user_tag_changed_user` (
  `user_no` varchar(64) NOT NULL COMMENT "用户编号",
  `batch_time` datetime NOT NULL COMMENT "最近一次进入增量批次的时间"
) ENGINE=OLAP
UNIQUE KEY(`user_no`)
COMMENT '产品用户标签宽表增量用户中间表'
DISTRIBUTED BY HASH(`user_no`) BUCKETS AUTO
PROPERTIES (
"replication_allocation" = "tag.location.default: 1",
"storage_medium" = "hdd",
"storage_format" = "V2",
"light_schema_change" = "true",
"enable_unique_key_merge_on_write" = "true",
"function_column.sequence_col" = "batch_time"
);
