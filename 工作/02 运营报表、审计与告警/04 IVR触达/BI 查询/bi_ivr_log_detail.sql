-- ============================================================
-- 表名: dws_product_ivr_log_detail
-- 描述: IVR触达记录与授信表关联宽表，每个用户一行，
--       含最多12段旅程记录，每段8个独立字段
-- ============================================================

-- ===================== 一、创表语句 =====================
CREATE TABLE dw_ops.dws_ops_ivr_log_detail (
                                               user_no                VARCHAR(64)     NOT NULL DEFAULT ''   COMMENT '用户编号',
                                               id                     BIGINT          DEFAULT NULL          COMMENT '主键',
                                               segment                VARCHAR(20)     NOT NULL DEFAULT ''   COMMENT '客群分段',
                                               send_stage             VARCHAR(16)     NOT NULL DEFAULT ''   COMMENT '触达阶段',
                                               apply_amount           DECIMAL(20,2)   DEFAULT NULL          COMMENT '申请金额',
                                               credit_line            DECIMAL(20,2)   DEFAULT NULL          COMMENT '授信额度',
                                               created_time           DATETIME        DEFAULT NULL          COMMENT '注册时间(授信表)',
    -- 第1次旅程
                                               send_time1             DATETIME        DEFAULT NULL          COMMENT '触达时间1',
                                               send_journey_code1     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码1',
                                               send_journey_status1   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态1',
                                               call_time1             DATETIME        DEFAULT NULL          COMMENT '外呼时间1',
                                               call_journey_code1     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码1',
                                               call_journey_status1   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态1',
                                               call_result1           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果1',
                                               duration1              INT             DEFAULT NULL          COMMENT '通话时长(秒)1',
    -- 第2次旅程
                                               send_time2             DATETIME        DEFAULT NULL          COMMENT '触达时间2',
                                               send_journey_code2     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码2',
                                               send_journey_status2   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态2',
                                               call_time2             DATETIME        DEFAULT NULL          COMMENT '外呼时间2',
                                               call_journey_code2     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码2',
                                               call_journey_status2   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态2',
                                               call_result2           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果2',
                                               duration2              INT             DEFAULT NULL          COMMENT '通话时长(秒)2',
    -- 第3次旅程
                                               send_time3             DATETIME        DEFAULT NULL          COMMENT '触达时间3',
                                               send_journey_code3     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码3',
                                               send_journey_status3   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态3',
                                               call_time3             DATETIME        DEFAULT NULL          COMMENT '外呼时间3',
                                               call_journey_code3     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码3',
                                               call_journey_status3   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态3',
                                               call_result3           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果3',
                                               duration3              INT             DEFAULT NULL          COMMENT '通话时长(秒)3',
    -- 第4次旅程
                                               send_time4             DATETIME        DEFAULT NULL          COMMENT '触达时间4',
                                               send_journey_code4     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码4',
                                               send_journey_status4   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态4',
                                               call_time4             DATETIME        DEFAULT NULL          COMMENT '外呼时间4',
                                               call_journey_code4     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码4',
                                               call_journey_status4   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态4',
                                               call_result4           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果4',
                                               duration4              INT             DEFAULT NULL          COMMENT '通话时长(秒)4',
    -- 第5次旅程
                                               send_time5             DATETIME        DEFAULT NULL          COMMENT '触达时间5',
                                               send_journey_code5     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码5',
                                               send_journey_status5   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态5',
                                               call_time5             DATETIME        DEFAULT NULL          COMMENT '外呼时间5',
                                               call_journey_code5     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码5',
                                               call_journey_status5   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态5',
                                               call_result5           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果5',
                                               duration5              INT             DEFAULT NULL          COMMENT '通话时长(秒)5',
    -- 第6次旅程
                                               send_time6             DATETIME        DEFAULT NULL          COMMENT '触达时间6',
                                               send_journey_code6     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码6',
                                               send_journey_status6   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态6',
                                               call_time6             DATETIME        DEFAULT NULL          COMMENT '外呼时间6',
                                               call_journey_code6     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码6',
                                               call_journey_status6   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态6',
                                               call_result6           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果6',
                                               duration6              INT             DEFAULT NULL          COMMENT '通话时长(秒)6',
    -- 第7次旅程
                                               send_time7             DATETIME        DEFAULT NULL          COMMENT '触达时间7',
                                               send_journey_code7     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码7',
                                               send_journey_status7   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态7',
                                               call_time7             DATETIME        DEFAULT NULL          COMMENT '外呼时间7',
                                               call_journey_code7     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码7',
                                               call_journey_status7   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态7',
                                               call_result7           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果7',
                                               duration7              INT             DEFAULT NULL          COMMENT '通话时长(秒)7',
    -- 第8次旅程
                                               send_time8             DATETIME        DEFAULT NULL          COMMENT '触达时间8',
                                               send_journey_code8     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码8',
                                               send_journey_status8   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态8',
                                               call_time8             DATETIME        DEFAULT NULL          COMMENT '外呼时间8',
                                               call_journey_code8     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码8',
                                               call_journey_status8   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态8',
                                               call_result8           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果8',
                                               duration8              INT             DEFAULT NULL          COMMENT '通话时长(秒)8',
    -- 第9次旅程
                                               send_time9             DATETIME        DEFAULT NULL          COMMENT '触达时间9',
                                               send_journey_code9     VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码9',
                                               send_journey_status9   VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态9',
                                               call_time9             DATETIME        DEFAULT NULL          COMMENT '外呼时间9',
                                               call_journey_code9     VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码9',
                                               call_journey_status9   VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态9',
                                               call_result9           VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果9',
                                               duration9              INT             DEFAULT NULL          COMMENT '通话时长(秒)9',
    -- 第10次旅程
                                               send_time10            DATETIME        DEFAULT NULL          COMMENT '触达时间10',
                                               send_journey_code10    VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码10',
                                               send_journey_status10  VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态10',
                                               call_time10            DATETIME        DEFAULT NULL          COMMENT '外呼时间10',
                                               call_journey_code10    VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码10',
                                               call_journey_status10  VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态10',
                                               call_result10          VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果10',
                                               duration10             INT             DEFAULT NULL          COMMENT '通话时长(秒)10',
    -- 第11次旅程
                                               send_time11            DATETIME        DEFAULT NULL          COMMENT '触达时间11',
                                               send_journey_code11    VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码11',
                                               send_journey_status11  VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态11',
                                               call_time11            DATETIME        DEFAULT NULL          COMMENT '外呼时间11',
                                               call_journey_code11    VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码11',
                                               call_journey_status11  VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态11',
                                               call_result11          VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果11',
                                               duration11             INT             DEFAULT NULL          COMMENT '通话时长(秒)11',
    -- 第12次旅程
                                               send_time12            DATETIME        DEFAULT NULL          COMMENT '触达时间12',
                                               send_journey_code12    VARCHAR(64)     DEFAULT NULL          COMMENT '触达旅程编码12',
                                               send_journey_status12  VARCHAR(32)     DEFAULT NULL          COMMENT '触达旅程状态12',
                                               call_time12            DATETIME        DEFAULT NULL          COMMENT '外呼时间12',
                                               call_journey_code12    VARCHAR(64)     DEFAULT NULL          COMMENT '外呼旅程编码12',
                                               call_journey_status12  VARCHAR(32)     DEFAULT NULL          COMMENT '外呼旅程状态12',
                                               call_result12          VARCHAR(32)     DEFAULT NULL          COMMENT '外呼结果12',
                                               duration12             INT             DEFAULT NULL          COMMENT '通话时长(秒)12',
                                               etl_time               DATETIME        DEFAULT CURRENT_TIMESTAMP COMMENT 'ETL时间'
) ENGINE=OLAP
UNIQUE KEY(user_no)
COMMENT 'IVR触达日志明细宽表'
DISTRIBUTED BY HASH(user_no) BUCKETS 10
PROPERTIES (
    "replication_num" = "1"
);


-- ===================== 二、插入语句 =====================
INSERT INTO dw_ops.dws_ops_ivr_log_detail (
    user_no, segment, send_stage,
    apply_amount, credit_line, created_time,
    send_time1,  send_journey_code1,  send_journey_status1,  call_time1,  call_journey_code1,  call_journey_status1,  call_result1,  duration1,
    send_time2,  send_journey_code2,  send_journey_status2,  call_time2,  call_journey_code2,  call_journey_status2,  call_result2,  duration2,
    send_time3,  send_journey_code3,  send_journey_status3,  call_time3,  call_journey_code3,  call_journey_status3,  call_result3,  duration3,
    send_time4,  send_journey_code4,  send_journey_status4,  call_time4,  call_journey_code4,  call_journey_status4,  call_result4,  duration4,
    send_time5,  send_journey_code5,  send_journey_status5,  call_time5,  call_journey_code5,  call_journey_status5,  call_result5,  duration5,
    send_time6,  send_journey_code6,  send_journey_status6,  call_time6,  call_journey_code6,  call_journey_status6,  call_result6,  duration6,
    send_time7,  send_journey_code7,  send_journey_status7,  call_time7,  call_journey_code7,  call_journey_status7,  call_result7,  duration7,
    send_time8,  send_journey_code8,  send_journey_status8,  call_time8,  call_journey_code8,  call_journey_status8,  call_result8,  duration8,
    send_time9,  send_journey_code9,  send_journey_status9,  call_time9,  call_journey_code9,  call_journey_status9,  call_result9,  duration9,
    send_time10, send_journey_code10, send_journey_status10, call_time10, call_journey_code10, call_journey_status10, call_result10, duration10,
    send_time11, send_journey_code11, send_journey_status11, call_time11, call_journey_code11, call_journey_status11, call_result11, duration11,
    send_time12, send_journey_code12, send_journey_status12, call_time12, call_journey_code12, call_journey_status12, call_result12, duration12
)
WITH
-- Step 1: 对每个用户的 IVR 记录按 send_time 排序编号（最多取12条）
numbered_ivr AS (
    SELECT
        user_no,
        segment,
        send_stage,
        send_time,
        send_journey_code,
        send_journey_status,
        call_time,
        call_journey_code,
        call_journey_status,
        call_result,
        duration,
        ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY send_time ASC) AS rn
    FROM ods_ops.jet_crm_ivr_reach_record
    WHERE del_flag = 0
      AND send_time IS NOT NULL
),

-- Step 2: 取每个用户最新一条记录的客群分段/触达阶段（按 send_time 最新）
user_base AS (
    SELECT
        n.user_no,
        n.segment,
        n.send_stage
    FROM numbered_ivr n
             INNER JOIN (
        SELECT user_no, MAX(rn) AS max_rn
        FROM numbered_ivr
        GROUP BY user_no
    ) m ON n.user_no = m.user_no AND n.rn = m.max_rn
)

-- Step 3: 行转列（Pivot），每个字段独立一列，每个 user_no 生成一行
SELECT
    b.user_no,
    b.segment,
    b.send_stage,
    c.apply_amount,
    c.credit_line,
    c.created_time,
    -- 第1次
    MAX(CASE WHEN n.rn = 1  THEN n.send_time           END) AS send_time1,
    MAX(CASE WHEN n.rn = 1  THEN n.send_journey_code   END) AS send_journey_code1,
    MAX(CASE WHEN n.rn = 1  THEN n.send_journey_status END) AS send_journey_status1,
    MAX(CASE WHEN n.rn = 1  THEN n.call_time           END) AS call_time1,
    MAX(CASE WHEN n.rn = 1  THEN n.call_journey_code   END) AS call_journey_code1,
    MAX(CASE WHEN n.rn = 1  THEN n.call_journey_status END) AS call_journey_status1,
    MAX(CASE WHEN n.rn = 1  THEN n.call_result         END) AS call_result1,
    MAX(CASE WHEN n.rn = 1  THEN n.duration            END) AS duration1,
    -- 第2次
    MAX(CASE WHEN n.rn = 2  THEN n.send_time           END) AS send_time2,
    MAX(CASE WHEN n.rn = 2  THEN n.send_journey_code   END) AS send_journey_code2,
    MAX(CASE WHEN n.rn = 2  THEN n.send_journey_status END) AS send_journey_status2,
    MAX(CASE WHEN n.rn = 2  THEN n.call_time           END) AS call_time2,
    MAX(CASE WHEN n.rn = 2  THEN n.call_journey_code   END) AS call_journey_code2,
    MAX(CASE WHEN n.rn = 2  THEN n.call_journey_status END) AS call_journey_status2,
    MAX(CASE WHEN n.rn = 2  THEN n.call_result         END) AS call_result2,
    MAX(CASE WHEN n.rn = 2  THEN n.duration            END) AS duration2,
    -- 第3次
    MAX(CASE WHEN n.rn = 3  THEN n.send_time           END) AS send_time3,
    MAX(CASE WHEN n.rn = 3  THEN n.send_journey_code   END) AS send_journey_code3,
    MAX(CASE WHEN n.rn = 3  THEN n.send_journey_status END) AS send_journey_status3,
    MAX(CASE WHEN n.rn = 3  THEN n.call_time           END) AS call_time3,
    MAX(CASE WHEN n.rn = 3  THEN n.call_journey_code   END) AS call_journey_code3,
    MAX(CASE WHEN n.rn = 3  THEN n.call_journey_status END) AS call_journey_status3,
    MAX(CASE WHEN n.rn = 3  THEN n.call_result         END) AS call_result3,
    MAX(CASE WHEN n.rn = 3  THEN n.duration            END) AS duration3,
    -- 第4次
    MAX(CASE WHEN n.rn = 4  THEN n.send_time           END) AS send_time4,
    MAX(CASE WHEN n.rn = 4  THEN n.send_journey_code   END) AS send_journey_code4,
    MAX(CASE WHEN n.rn = 4  THEN n.send_journey_status END) AS send_journey_status4,
    MAX(CASE WHEN n.rn = 4  THEN n.call_time           END) AS call_time4,
    MAX(CASE WHEN n.rn = 4  THEN n.call_journey_code   END) AS call_journey_code4,
    MAX(CASE WHEN n.rn = 4  THEN n.call_journey_status END) AS call_journey_status4,
    MAX(CASE WHEN n.rn = 4  THEN n.call_result         END) AS call_result4,
    MAX(CASE WHEN n.rn = 4  THEN n.duration            END) AS duration4,
    -- 第5次
    MAX(CASE WHEN n.rn = 5  THEN n.send_time           END) AS send_time5,
    MAX(CASE WHEN n.rn = 5  THEN n.send_journey_code   END) AS send_journey_code5,
    MAX(CASE WHEN n.rn = 5  THEN n.send_journey_status END) AS send_journey_status5,
    MAX(CASE WHEN n.rn = 5  THEN n.call_time           END) AS call_time5,
    MAX(CASE WHEN n.rn = 5  THEN n.call_journey_code   END) AS call_journey_code5,
    MAX(CASE WHEN n.rn = 5  THEN n.call_journey_status END) AS call_journey_status5,
    MAX(CASE WHEN n.rn = 5  THEN n.call_result         END) AS call_result5,
    MAX(CASE WHEN n.rn = 5  THEN n.duration            END) AS duration5,
    -- 第6次
    MAX(CASE WHEN n.rn = 6  THEN n.send_time           END) AS send_time6,
    MAX(CASE WHEN n.rn = 6  THEN n.send_journey_code   END) AS send_journey_code6,
    MAX(CASE WHEN n.rn = 6  THEN n.send_journey_status END) AS send_journey_status6,
    MAX(CASE WHEN n.rn = 6  THEN n.call_time           END) AS call_time6,
    MAX(CASE WHEN n.rn = 6  THEN n.call_journey_code   END) AS call_journey_code6,
    MAX(CASE WHEN n.rn = 6  THEN n.call_journey_status END) AS call_journey_status6,
    MAX(CASE WHEN n.rn = 6  THEN n.call_result         END) AS call_result6,
    MAX(CASE WHEN n.rn = 6  THEN n.duration            END) AS duration6,
    -- 第7次
    MAX(CASE WHEN n.rn = 7  THEN n.send_time           END) AS send_time7,
    MAX(CASE WHEN n.rn = 7  THEN n.send_journey_code   END) AS send_journey_code7,
    MAX(CASE WHEN n.rn = 7  THEN n.send_journey_status END) AS send_journey_status7,
    MAX(CASE WHEN n.rn = 7  THEN n.call_time           END) AS call_time7,
    MAX(CASE WHEN n.rn = 7  THEN n.call_journey_code   END) AS call_journey_code7,
    MAX(CASE WHEN n.rn = 7  THEN n.call_journey_status END) AS call_journey_status7,
    MAX(CASE WHEN n.rn = 7  THEN n.call_result         END) AS call_result7,
    MAX(CASE WHEN n.rn = 7  THEN n.duration            END) AS duration7,
    -- 第8次
    MAX(CASE WHEN n.rn = 8  THEN n.send_time           END) AS send_time8,
    MAX(CASE WHEN n.rn = 8  THEN n.send_journey_code   END) AS send_journey_code8,
    MAX(CASE WHEN n.rn = 8  THEN n.send_journey_status END) AS send_journey_status8,
    MAX(CASE WHEN n.rn = 8  THEN n.call_time           END) AS call_time8,
    MAX(CASE WHEN n.rn = 8  THEN n.call_journey_code   END) AS call_journey_code8,
    MAX(CASE WHEN n.rn = 8  THEN n.call_journey_status END) AS call_journey_status8,
    MAX(CASE WHEN n.rn = 8  THEN n.call_result         END) AS call_result8,
    MAX(CASE WHEN n.rn = 8  THEN n.duration            END) AS duration8,
    -- 第9次
    MAX(CASE WHEN n.rn = 9  THEN n.send_time           END) AS send_time9,
    MAX(CASE WHEN n.rn = 9  THEN n.send_journey_code   END) AS send_journey_code9,
    MAX(CASE WHEN n.rn = 9  THEN n.send_journey_status END) AS send_journey_status9,
    MAX(CASE WHEN n.rn = 9  THEN n.call_time           END) AS call_time9,
    MAX(CASE WHEN n.rn = 9  THEN n.call_journey_code   END) AS call_journey_code9,
    MAX(CASE WHEN n.rn = 9  THEN n.call_journey_status END) AS call_journey_status9,
    MAX(CASE WHEN n.rn = 9  THEN n.call_result         END) AS call_result9,
    MAX(CASE WHEN n.rn = 9  THEN n.duration            END) AS duration9,
    -- 第10次
    MAX(CASE WHEN n.rn = 10 THEN n.send_time           END) AS send_time10,
    MAX(CASE WHEN n.rn = 10 THEN n.send_journey_code   END) AS send_journey_code10,
    MAX(CASE WHEN n.rn = 10 THEN n.send_journey_status END) AS send_journey_status10,
    MAX(CASE WHEN n.rn = 10 THEN n.call_time           END) AS call_time10,
    MAX(CASE WHEN n.rn = 10 THEN n.call_journey_code   END) AS call_journey_code10,
    MAX(CASE WHEN n.rn = 10 THEN n.call_journey_status END) AS call_journey_status10,
    MAX(CASE WHEN n.rn = 10 THEN n.call_result         END) AS call_result10,
    MAX(CASE WHEN n.rn = 10 THEN n.duration            END) AS duration10,
    -- 第11次
    MAX(CASE WHEN n.rn = 11 THEN n.send_time           END) AS send_time11,
    MAX(CASE WHEN n.rn = 11 THEN n.send_journey_code   END) AS send_journey_code11,
    MAX(CASE WHEN n.rn = 11 THEN n.send_journey_status END) AS send_journey_status11,
    MAX(CASE WHEN n.rn = 11 THEN n.call_time           END) AS call_time11,
    MAX(CASE WHEN n.rn = 11 THEN n.call_journey_code   END) AS call_journey_code11,
    MAX(CASE WHEN n.rn = 11 THEN n.call_journey_status END) AS call_journey_status11,
    MAX(CASE WHEN n.rn = 11 THEN n.call_result         END) AS call_result11,
    MAX(CASE WHEN n.rn = 11 THEN n.duration            END) AS duration11,
    -- 第12次
    MAX(CASE WHEN n.rn = 12 THEN n.send_time           END) AS send_time12,
    MAX(CASE WHEN n.rn = 12 THEN n.send_journey_code   END) AS send_journey_code12,
    MAX(CASE WHEN n.rn = 12 THEN n.send_journey_status END) AS send_journey_status12,
    MAX(CASE WHEN n.rn = 12 THEN n.call_time           END) AS call_time12,
    MAX(CASE WHEN n.rn = 12 THEN n.call_journey_code   END) AS call_journey_code12,
    MAX(CASE WHEN n.rn = 12 THEN n.call_journey_status END) AS call_journey_status12,
    MAX(CASE WHEN n.rn = 12 THEN n.call_result         END) AS call_result12,
    MAX(CASE WHEN n.rn = 12 THEN n.duration            END) AS duration12
FROM user_base b
         LEFT JOIN numbered_ivr n ON b.user_no = n.user_no AND n.rn <= 12
         LEFT JOIN ods_product.jet_lps_lps_flow_credit c ON b.user_no COLLATE utf8mb4_unicode_ci = c.user_no COLLATE utf8mb4_unicode_ci
GROUP BY
    b.user_no,
    b.segment,
    b.send_stage,
    c.apply_amount,
    c.credit_line,
    c.created_time;
-- ===================== 二、插入语句 =====================
select * from dw_ops.dws_ops_ivr_log_detail
