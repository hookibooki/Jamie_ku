-- 2026-11-30：模型触发不筛model_version，v1改v2/软删也触发清理；KYC事件范围保持原样。
-- Stg2 测试环境：由环境一当前调度SQL同步。
-- ODS 使用 *_stg2，加工结果写入 dw_*_stg2；dw_risk.riskpolicy_onboarding_base_yhl 保持共用。

-- 海豚调度前置节点：物化最近2小时发生变化的用户。
-- 30分钟调度 + 2小时重叠窗口，用于容忍漏跑和上游同步延迟。
INSERT INTO dw_product_stg2.stg_product_user_tag_changed_user
(
    `user_no`,
    `batch_time`
)
WITH run_window AS (
    SELECT
        DATE_SUB(NOW(), INTERVAL 2 HOUR) AS window_start,
        NOW() AS window_end
)
SELECT
    delta.user_no,
    NOW() AS batch_time
FROM (
    SELECT u.user_no
    FROM ods_product_stg2.jet_ucs_lps_user u CROSS JOIN run_window w
    WHERE COALESCE(u.updated_time, u.created_time) >= w.window_start
      AND COALESCE(u.updated_time, u.created_time) < w.window_end
    UNION ALL
    SELECT e.user_no
    FROM ods_product_stg2.jet_ucs_lps_user_ext e CROSS JOIN run_window w
    WHERE COALESCE(e.updated_time, e.created_time) >= w.window_start
      AND COALESCE(e.updated_time, e.created_time) < w.window_end
    UNION ALL
    SELECT i.user_no
    FROM dw_product_stg2.dwd_lps_user_income i CROSS JOIN run_window w
    WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
      AND COALESCE(i.updated_time, i.created_time) < w.window_end
    UNION ALL
    SELECT a.user_no
    FROM dw_market_stg2.dm_user_register_attribution a CROSS JOIN run_window w
    WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
      AND COALESCE(a.updated_time, a.created_time) < w.window_end
    UNION ALL
    SELECT a.user_no
    FROM ods_market_stg2.jet_mos_mos_user_complete_attribution a CROSS JOIN run_window w
    WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
      AND COALESCE(a.updated_time, a.created_time) < w.window_end
    UNION ALL
    SELECT p.user_no
    FROM dw_product_stg2.dwd_lps_flow_pre p CROSS JOIN run_window w
    WHERE COALESCE(p.updated_time, p.created_time) >= w.window_start
      AND COALESCE(p.updated_time, p.created_time) < w.window_end
    UNION ALL
    /* web_source分组变化触发 */
    SELECT u.user_no
    FROM ods_product_stg2.jet_lps_lps_web_source ws CROSS JOIN run_window w
    INNER JOIN ods_product_stg2.jet_ucs_lps_user u ON ws.inner_device_id = u.inner_device_id
    WHERE u.inner_device_id IS NOT NULL AND u.inner_device_id <> ''
      AND COALESCE(ws.updated_time, ws.created_time) >= w.window_start
      AND COALESCE(ws.updated_time, ws.created_time) < w.window_end
    UNION ALL
    SELECT l.user_no
    FROM ods_product_stg2.jet_ucs_lps_login_log l CROSS JOIN run_window w
    WHERE COALESCE(l.updated_time, l.created_time) >= w.window_start
      AND COALESCE(l.updated_time, l.created_time) < w.window_end
    UNION ALL
    SELECT a.user_no
    FROM ods_product_stg2.jet_ucs_ucs_user_agent_info a CROSS JOIN run_window w
    WHERE COALESCE(a.updated_time, a.created_time) >= w.window_start
      AND COALESCE(a.updated_time, a.created_time) < w.window_end
    UNION ALL
    -- OB补件新增/更新/软删触发重算；触发端不筛补件类型或删除标志。
    SELECT s.user_no
    FROM ods_product_stg2.jet_lps_lps_flow_credit_supplement s CROSS JOIN run_window w
    WHERE COALESCE(s.updated_time, s.created_time) >= w.window_start
      AND COALESCE(s.updated_time, s.created_time) < w.window_end
    UNION ALL
    SELECT c.user_no
    FROM ods_product_stg2.jet_lps_lps_flow_credit c CROSS JOIN run_window w
    WHERE COALESCE(c.updated_time, c.created_time) >= w.window_start
      AND COALESCE(c.updated_time, c.created_time) < w.window_end
    UNION ALL
    SELECT m.user_no
    FROM ods_product_stg2.jet_lps_lps_marketing_auth_log m CROSS JOIN run_window w
    WHERE COALESCE(m.updated_time, m.created_time) >= w.window_start
      AND COALESCE(m.updated_time, m.created_time) < w.window_end
    UNION ALL
    SELECT o.user_no
    FROM ods_product_stg2.jet_lps_lps_onfido_callback o CROSS JOIN run_window w
    WHERE o.created_time >= w.window_start AND o.created_time < w.window_end
    UNION ALL
    SELECT k.user_no
    FROM ods_product_stg2.jet_lps_lps_user_kyc k CROSS JOIN run_window w
    WHERE COALESCE(k.updated_time, k.created_time) >= w.window_start
      AND COALESCE(k.updated_time, k.created_time) < w.window_end
    UNION ALL
    SELECT i.user_no
    FROM ods_product_stg2.jet_lps_lps_user_iban i CROSS JOIN run_window w
    WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
      AND COALESCE(i.updated_time, i.created_time) < w.window_end
    UNION ALL
    SELECT l.user_no
    FROM ods_loancore_stg2.jet_ams_cl_credit_limit l CROSS JOIN run_window w
    -- 到期当天仍有效；次日零点到期，即使业务记录未更新也需刷新。
    WHERE (
            COALESCE(l.updated_time, l.created_time) >= w.window_start
        AND COALESCE(l.updated_time, l.created_time) < w.window_end
    )
       OR (
            DATE_ADD(l.expire_date, INTERVAL 1 DAY) >= w.window_start
        AND DATE_ADD(l.expire_date, INTERVAL 1 DAY) < w.window_end
    )
    UNION ALL
    SELECT d.user_no
    FROM ods_product_stg2.jet_lps_lps_flow_drawdown d CROSS JOIN run_window w
    WHERE COALESCE(d.updated_time, d.created_time) >= w.window_start
      AND COALESCE(d.updated_time, d.created_time) < w.window_end
    UNION ALL
    SELECT r.userno AS user_no
    FROM dw_risk.riskpolicy_onboarding_base_yhl r CROSS JOIN run_window w
    WHERE r.date_appl1 >= DATE(w.window_start)
      AND r.date_appl1 < DATE_ADD(DATE(w.window_end), INTERVAL 1 DAY)
    UNION ALL
    SELECT n.user_no
    FROM ods_loancore_stg2.jet_lcs_ln_loan_note n CROSS JOIN run_window w
    WHERE COALESCE(n.updated_time, n.created_time) >= w.window_start
      AND COALESCE(n.updated_time, n.created_time) < w.window_end
    UNION ALL
    SELECT v.user_no
    FROM ods_product_stg2.jet_lps_lps_flow_income_verify v CROSS JOIN run_window w
    WHERE COALESCE(v.updated_time, v.created_time) >= w.window_start
      AND COALESCE(v.updated_time, v.created_time) < w.window_end
    UNION ALL
    SELECT i.user_no
    FROM ods_product_stg2.jet_lps_lps_user_income i CROSS JOIN run_window w
    WHERE COALESCE(i.updated_time, i.created_time) >= w.window_start
      AND COALESCE(i.updated_time, i.created_time) < w.window_end
    UNION ALL
    SELECT o.user_no
    FROM ods_product_stg2.jet_lps_lps_ob_main o CROSS JOIN run_window w
    WHERE COALESCE(o.updated_time, o.created_time) >= w.window_start
      AND COALESCE(o.updated_time, o.created_time) < w.window_end
    UNION ALL
    -- 管制新增、解除和软删除均纳入增量；此处不能仅筛ACTIVE。
    SELECT ur.user_no
    FROM ods_product_stg2.jet_ucs_ucs_user_restriction ur CROSS JOIN run_window w
    WHERE COALESCE(ur.updated_time, ur.created_time) >= w.window_start
      AND COALESCE(ur.updated_time, ur.created_time) < w.window_end
    UNION ALL
    -- 只刷新本窗口内新增/更新或刚到期的禁审记录，避免反复扫描全部仍在禁审用户。
    SELECT br.ban_no AS user_no
    FROM ods_product_stg2.jet_lps_lps_ban_record br CROSS JOIN run_window w
    WHERE (
            COALESCE(br.updated_time, br.created_time) >= w.window_start
        AND COALESCE(br.updated_time, br.created_time) <  w.window_end
    )
       OR (
            br.expire_time >= w.window_start
        AND br.expire_time <  w.window_end
    )
    UNION ALL
    SELECT e.user_no
    FROM ods_product_stg2.jet_lps_lps_report_event e CROSS JOIN run_window w
    WHERE e.created_time >= w.window_start AND e.created_time < w.window_end
    UNION ALL
    SELECT o.user_no
    FROM ods_ops_stg2.jet_crm_outbound_call_record o CROSS JOIN run_window w
    WHERE (
            COALESCE(o.updated_time, o.created_time) >= w.window_start
        AND COALESCE(o.updated_time, o.created_time) < w.window_end
    )
       OR (
            o.callback_time >= w.window_start
        AND o.callback_time < w.window_end
    )
    UNION ALL
    -- 模型特征变更触发：不筛del_flag/feature_key/model_code，软删或改键也需清理旧等级。
    SELECT f.user_no
    FROM ods_market_stg2.jet_mos_mos_user_model_feature f CROSS JOIN run_window w
    WHERE (
            COALESCE(f.updated_time, f.created_time) >= w.window_start
        AND COALESCE(f.updated_time, f.created_time) < w.window_end
    ) OR (
            f.sync_time >= w.window_start
        AND f.sync_time < w.window_end
    )
) delta 
left join ods_product_stg2.jet_ucs_lps_user for_del on delta.user_no = for_del.user_no
WHERE delta.user_no IS NOT NULL
and for_del.del_flag=0
GROUP BY delta.user_no;


