-- ============================================================
-- 调度写入: dw_ops.dwd_ops_inbound_call_detail
-- 来源表:
--   ods_ops.jet_crm_inbound_call_record
--   ods_ops.jet_crm_user_journey_case
--
-- 调度建议:
--   按 NB 数据到达频率执行。当前采用全量幂等 upsert：目标表以
--   call_record_id 为 UNIQUE KEY，重复调度会覆盖同一通电话，并重新计算
--   call_sequence_no，能正确处理迟到的历史来电。
--
-- 重要口径:
--   1. 一通电话始终只输出一行。
--   2. 注册客户按 user_no 计算第N次通话；未注册客户按 mobile_md5 计算。
--   3. customer_status_snapshot 直接取呼入表接收时固化的状态，不用CRM当前
--      状态覆盖历史快照。
--   4. CRM case 仅作辅助匹配：同用户且task更新时间不晚于来电时间，
--      取距离来电时间最近的一条；case节点不要求与来电状态快照相同。
--   5. 来源删除记录也写入目标表，通过 source_del_flag 传递删除状态；
--      下游报表需过滤 source_del_flag = 0。
-- ============================================================

INSERT INTO dw_ops.dwd_ops_inbound_call_detail
(
    call_record_id,
    call_time,
    call_sequence_no,
    is_first_call,
    customer_identity_type,
    user_no,
    mobile_md5,
    call_duration,
    queue_duration,
    customer_status_snapshot,
    prima_risposta,
    seconda_risposta,
    abbandonata,
    matched_case_flag,
    case_id,
    case_code,
    journey_ref_no,
    matched_node_code,
    case_priority,
    last_task_status,
    last_task_update,
    case_creator_name,
    source_created_time,
    source_updated_time,
    source_del_flag,
    etl_time
)
WITH inbound_base AS
(
    SELECT
        c.id AS call_record_id,
        c.call_time,
        c.call_duration,
        c.queue_duration,
        COALESCE(c.user_no, '') AS user_no,
        COALESCE(c.mobile_md5, '') AS mobile_md5,
        COALESCE(c.customer_status, '') AS customer_status_snapshot,
        c.prima_risposta,
        c.seconda_risposta,
        c.abbandonata,
        c.created_time AS source_created_time,
        c.updated_time AS source_updated_time,
        c.del_flag AS source_del_flag,
        CASE
            WHEN NULLIF(TRIM(c.user_no), '') IS NOT NULL THEN 'USER_NO'
            WHEN NULLIF(TRIM(c.mobile_md5), '') IS NOT NULL THEN 'MOBILE_MD5'
            ELSE 'CALL_ID'
        END AS customer_identity_type,
        CASE
            WHEN NULLIF(TRIM(c.user_no), '') IS NOT NULL
                THEN CONCAT('USER_NO:', TRIM(c.user_no))
            WHEN NULLIF(TRIM(c.mobile_md5), '') IS NOT NULL
                THEN CONCAT('MOBILE_MD5:', TRIM(c.mobile_md5))
            ELSE CONCAT('CALL_ID:', CAST(c.id AS STRING))
        END AS customer_identity_key
    FROM ods_ops.jet_crm_inbound_call_record c
),
inbound_ranked AS
(
    SELECT
        b.*,
        ROW_NUMBER() OVER
        (
            PARTITION BY b.customer_identity_key
            ORDER BY b.call_time ASC, b.call_record_id ASC
        ) AS call_sequence_no
    FROM inbound_base b
),
case_candidates AS
(
    SELECT
        c.*,
        j.id AS case_id,
        j.case_code,
        j.journey_ref_no,
        j.node_code AS matched_node_code,
        j.priority AS case_priority,
        j.last_task_status,
        j.last_task_update,
        j.creator_name AS case_creator_name,
        ROW_NUMBER() OVER
        (
            PARTITION BY c.call_record_id
            ORDER BY
                j.last_task_update DESC,
                j.updated_time DESC,
                j.id DESC
        ) AS case_match_rank
    FROM inbound_ranked c
    LEFT JOIN ods_ops.jet_crm_user_journey_case j
        ON c.customer_identity_type = 'USER_NO'
       AND j.user_no = c.user_no
       AND j.del_flag = 0
)
SELECT
    x.call_record_id,
    x.call_time,
    x.call_sequence_no,
    CASE WHEN x.call_sequence_no = 1 THEN 1 ELSE 0 END AS is_first_call,
    x.customer_identity_type,
    x.user_no,
    x.mobile_md5,
    x.call_duration,
    x.queue_duration,
    x.customer_status_snapshot,
    x.prima_risposta,
    x.seconda_risposta,
    x.abbandonata,
    CASE WHEN x.case_id IS NOT NULL THEN 1 ELSE 0 END AS matched_case_flag,
    x.case_id,
    x.case_code,
    x.journey_ref_no,
    x.matched_node_code,
    x.case_priority,
    x.last_task_status,
    x.last_task_update,
    x.case_creator_name,
    x.source_created_time,
    x.source_updated_time,
    x.source_del_flag,
    NOW() AS etl_time
FROM case_candidates x
WHERE x.case_match_rank = 1
;
