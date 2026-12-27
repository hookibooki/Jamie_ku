-- ============================================================
-- 表名: dw_ops.dws_ops_inbound_call_agg
-- 描述: Inbound 呼入多粒度统计表
--   同一张表内落 3 个粒度，用 'ALL' 占位区分：
--     1) 日 × 时段 : stat_day = yyyy-MM-dd, stat_zone = 0:00-2:00 ... 22:00-24:00
--     2) 日        : stat_day = yyyy-MM-dd, stat_zone = 'ALL'
--     3) 周(自然周): stat_day = 'ALL',      stat_zone = 'ALL'
--   自然周 = 周一 ~ 周日；stat_week 取该周首末日，格式如 2026.9.07-2026.9.13
--   时段   = 每天切 12 个，每 2 小时一个：0:00-2:00 ... 22:00-24:00
--   说明 : 没有月维度（stat_month 已按要求删除）
-- 数据来源: ods_ops.jet_crm_inbound_call_record（若实际库名不同，请自行替换）
-- 字段口径:
--   原始分子 / 分母字段：
--     call_num           呼入通数（来电总量）
--     customer_num       客户来电数（按 mobile_md5 去重）
--     answer_num         接通通数
--     answer_30s_num     30秒内接听通数
--     queue_duration_sum 排队（等待）时长总和（秒）
--     call_duration_sum  通话时长总和（秒）
--   比率字段（写入时按分子 / 分母算好）：
--     avg_queue_duration = queue_duration_sum / call_num
--     answer_30s_rate    = answer_30s_num     / call_num
--     avg_call_duration  = call_duration_sum  / answer_num
-- ============================================================

DROP TABLE IF EXISTS dw_ops.dws_ops_inbound_call_agg;

CREATE TABLE dw_ops.dws_ops_inbound_call_agg (
    stat_week           VARCHAR(32)     NOT NULL DEFAULT ''  COMMENT '自然周（周一~周日），格式如 2026.9.07-2026.9.13',
    stat_day            VARCHAR(16)     NOT NULL DEFAULT ''  COMMENT '统计日期 yyyy-MM-dd；周粒度行固定为 ALL',
    stat_zone           VARCHAR(16)     NOT NULL DEFAULT ''  COMMENT '两小时时段（如0:00-2:00）；日/周粒度行固定为ALL',

    -- 分子 / 分母原始字段
    call_num            BIGINT          NOT NULL DEFAULT 0   COMMENT '呼入通数（来电总量）',
    customer_num        BIGINT          NOT NULL DEFAULT 0   COMMENT '客户来电数（按 mobile_md5 去重）',
    answer_num          BIGINT          NOT NULL DEFAULT 0   COMMENT '接通通数（call_duration > 0）',
    answer_30s_num      BIGINT          NOT NULL DEFAULT 0   COMMENT '30秒内接听通数（call_duration > 0 且 queue_duration <= 30）',
    queue_duration_sum  BIGINT          NOT NULL DEFAULT 0   COMMENT '排队（等待）时长总和（秒）',
    call_duration_sum   BIGINT          NOT NULL DEFAULT 0   COMMENT '通话时长总和（秒）',

    -- 比率字段
    avg_queue_duration  DECIMAL(18,2)   NOT NULL DEFAULT 0   COMMENT '每通来电平均等待时长（秒）= queue_duration_sum / call_num',
    answer_30s_rate     DECIMAL(18,3)   NOT NULL DEFAULT 0   COMMENT '30秒内接听呼叫占比 = answer_30s_num / call_num',
    avg_call_duration   DECIMAL(18,2)   NOT NULL DEFAULT 0   COMMENT '每通对话平均持续时长（秒）= call_duration_sum / answer_num',

    etl_time            DATETIME        DEFAULT CURRENT_TIMESTAMP COMMENT 'ETL时间'
) ENGINE=OLAP
UNIQUE KEY(stat_week, stat_day, stat_zone)
COMMENT 'Inbound呼入多粒度统计表'
DISTRIBUTED BY HASH(stat_week, stat_day, stat_zone) BUCKETS 10
PROPERTIES (
    "replication_num" = "3"
);
