-- =====================================================================
-- Production field-level monitoring result table DDL (Doris 4.1.0)
-- Target DB: dw_product
-- One row = one monitor batch (batch_id) x one wide-table field (field_name)
-- Replication: 3 replicas, aligned with production standard tables
-- =====================================================================
drop table if exists `dw_product`.`dws_product_user_tag_wide_monitor`;
CREATE TABLE `dw_product`.`dws_product_user_tag_wide_monitor` (
    `monitor_date`                     DATE          NOT NULL COMMENT "monitor date",
    `batch_id`                         VARCHAR(64)   NOT NULL COMMENT "batch no: YYYYMMDD_HHMi_5m or YYYYMMDD_HHMi_daily",
    `field_name`                       VARCHAR(64)   NOT NULL COMMENT "wide-table field name; __user_existence__ for existence check",
    `monitor_time`                     DATETIME      NOT NULL COMMENT "execution time",
    `source_database`                  VARCHAR(64)   NULL COMMENT "field source db",
    `source_table`                     VARCHAR(128)  NULL COMMENT "field source tables, comma separated",
    `maintain_node`                    VARCHAR(128)  NULL COMMENT "dolphin node maintaining this field",
    `checked_user_count`               BIGINT        NULL COMMENT "users checked (excl. PENDING / USER_NOT_IN_WIDE)",
    `match_count`                      BIGINT        NULL COMMENT "MATCH users",
    `source_has_value_wide_null_count` BIGINT        NULL COMMENT "source has value but wide table NULL",
    `value_mismatch_count`             BIGINT        NULL COMMENT "expected value <> wide value (NULL-safe)",
    `wide_has_value_source_null_count` BIGINT        NULL COMMENT "wide table has value but source all NULL",
    `user_not_in_wide_count`           BIGINT        NULL COMMENT "users in scope but missing in wide table",
    `user_not_in_base_count`           BIGINT        NULL COMMENT "users in source tables but missing/invalid in user base",
    `pending_count`                    BIGINT        NULL COMMENT "PENDING users (scheduling lag)",
    `match_rate`                       DECIMAL(9,6)  NULL COMMENT "match_count / (checked_user_count - pending_count)",
    `sample_error_user_nos`            VARCHAR(2048) NULL COMMENT "sample error user_nos, up to 10, comma separated",
    `monitor_status`                   VARCHAR(16)   NULL COMMENT "SUCCESS / WARNING / FAILED",
    `error_message`                    VARCHAR(2048) NULL COMMENT "node-level error message (e.g. SQL failure)"
)
UNIQUE KEY(`monitor_date`, `batch_id`, `field_name`)
COMMENT 'product user tag wide table field monitoring result'
DISTRIBUTED BY HASH(`field_name`) BUCKETS 3
PROPERTIES (
    "replication_allocation" = "tag.location.default: 3",
    "min_load_replica_num" = "-1",
    "is_being_synced" = "false",
    "storage_medium" = "hdd",
    "storage_format" = "V2",
    "inverted_index_storage_format" = "V2",
    "enable_unique_key_merge_on_write" = "true",
    "light_schema_change" = "true",
    "disable_auto_compaction" = "false",
    "enable_single_replica_compaction" = "false"
);
