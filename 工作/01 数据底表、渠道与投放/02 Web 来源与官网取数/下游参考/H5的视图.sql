-- 由 product/sync_referrer_group.py 从 H5.sql 生成；请修改源 SQL 后重新同步。
-- 保留既有英文列名；列顺序随 H5.sql，新增 IBAN 与打开完件率字段。
CREATE VIEW `dw_product`.`ads_product_h5_funnel_conversion_view` (
    `date_d` COMMENT '日期',
    `channel` COMMENT '投放渠道',
    `referrer_group` COMMENT '组别',
    `time_window` COMMENT '时间窗口',
    `h5_first_open_uv` COMMENT 'H5 First Open用户数',
    `reg_uv` COMMENT '注册成功用户数',
    `reg_rate_pct` COMMENT '注册率%',
    `app_dl_view_uv` COMMENT 'App下载页曝光用户数',
    `app_dl_click_uv` COMMENT '点击下载App用户数',
    `app_dl_ctr_pct` COMMENT '下载点击率%',
    `app_login_uv` COMMENT 'App登录用户数',
    `kyc_start_uv` COMMENT '开始KYC用户数',
    `kyc_start_rate_bak_pct` COMMENT 'KYC发起率%_bak',
    `kyc_confirm_uv` COMMENT 'KYC Confirm用户数',
    `kyc_confirm_rate_pct` COMMENT 'KYC Confirm率%',
    `iban_pass_uv` COMMENT 'IBAN通过用户数',
    `iban_submit_uv` COMMENT 'IBAN提交用户数',
    `iban_fail_uv` COMMENT 'IBAN未通过用户数',
    `credit_finish_uv` COMMENT '完件用户数',
    `credit_finish_rate_pct` COMMENT '完件率%',
    `open_credit_finish_rate_pct` COMMENT '打开完件率%',
    `kyc_start_rate_pct` COMMENT 'KYC发起率%'
) COMMENT 'H5 落地页漏斗；逻辑与 H5.sql 同步，渠道 META/GOOGLE/All，窗口 D0/D7/Dn'
AS
WITH base AS (
    SELECT
        DATE(w.created_time) AS first_exposure_date,
        w.utm_source,
        w.inner_device_id,
        u.user_no,
        DATE(u.created_time) AS u_date,
        -- 补全聚合需要的view_id、click_id原始标识
        view.view_id,
        DATE(view.view_ct) AS view_date,
        click.click_id,
        DATE(click.click_ct) AS click_date,
        l.l_user_no,
        DATE(l.login_time) AS login_date,
        k.k_user_no,
        DATE(k.kyc_created_time) AS kyc_date,
        k.kyc_result, k.confirmed,
        i.i_user_no,
        DATE(i.iban_pass_time) AS iban_date,
        iban_sub.iban_submit_user_no,
        DATE(iban_sub.iban_submit_time) AS iban_submit_date,
        iban_fail.iban_fail_user_no,
        DATE(iban_fail.iban_fail_time) AS iban_fail_date,
        c.c_user_no,
        DATE(c.c_date) AS c_date,
      /* referrer_group：ODS字段优先，空值或OV回退原逻辑 */
CASE WHEN NULLIF(TRIM(w.referrer_group), '') IS NOT NULL
          AND UPPER(TRIM(w.referrer_group)) <> 'OV'
    THEN w.referrer_group
    ELSE COALESCE(CONCAT(
    /* 包含 entry 时增加 PC-，否则不加前缀 */
    CASE
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%entry%'
            THEN 'PC-'
        ELSE ''
    END,

    /* 页面分类 */
    CASE
        /* 来源：product/referrer_group_rules.json；先匹配 preapply，再匹配基础页。 */
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-personale-preapply%' THEN 'D1C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-rapido-preapply%' THEN 'D2C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-finanziamento-preapply%' THEN 'D3C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-piccolo-preapply%' THEN 'D4C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-3000-preapply%' THEN 'D5C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-1000-6000-preapply%' THEN 'D6C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-personale%' THEN 'D1'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-rapido%' THEN 'D2'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-finanziamento%' THEN 'D3'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-piccolo%' THEN 'D4'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-3000%' THEN 'D5'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-1000-6000%' THEN 'D6'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-veloce%'
          OR LOWER(COALESCE(w.referrer, '')) LIKE '%meta-landing%' THEN 'A'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-a-rate%'
          OR LOWER(COALESCE(w.referrer, '')) LIKE '%loan-selector-landing%' THEN 'B'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-online/prestito-breve-preapply%' THEN 'C1'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-preapply%'
          OR LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-online/preapply%' THEN 'C'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-online/richiesta-ricevuta%'
          OR LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-online/scarica-app%' THEN 'WJ'
        WHEN LOWER(COALESCE(w.referrer, '')) LIKE '%prestito-eapply%' THEN 'E'
        ELSE 'OV'
    END,

    /* 提取类似 1000-euro 的四位数字 */
    CASE
        WHEN REGEXP_EXTRACT(
            LOWER(COALESCE(w.referrer, '')),
            '(^|[^0-9])([0-9]{4})-euro',
            2
        ) <> ''
        THEN CONCAT(
            '-',
            REGEXP_EXTRACT(
                LOWER(COALESCE(w.referrer, '')),
                '(^|[^0-9])([0-9]{4})-euro',
                2
            )
        )
        ELSE ''
    END
), 'OV')
END AS `referrer_group`,
        CASE
            WHEN LOWER(w.utm_source) LIKE '%google%' THEN 'GOOGLE'
            WHEN LOWER(w.utm_source) REGEXP 'facebook|fb|instagram' THEN 'META'
        END AS `channel`
    FROM ods_product.jet_lps_lps_web_source w
    LEFT JOIN dw_product.jet_ucs_lps_user u ON w.inner_device_id = u.inner_device_id
    LEFT JOIN (SELECT inner_device_id view_id, created_time view_ct FROM dw_product.jet_lps_lps_report_event WHERE report_event_name='h5_app_download_view') view
        ON w.inner_device_id=view.view_id AND view.view_ct>u.created_time
    LEFT JOIN (SELECT inner_device_id click_id, created_time click_ct FROM dw_product.jet_lps_lps_report_event WHERE report_event_name='h5_app_download_continue_click') click
        ON w.inner_device_id=click.click_id AND click.click_ct>view.view_ct AND click.click_ct>u.created_time
    LEFT JOIN (SELECT user_no l_user_no, login_time FROM ods_product.jet_ucs_lps_login_log WHERE client_type IN ('Android','iOS')) l
        ON u.user_no=l.l_user_no
    LEFT JOIN (SELECT user_no k_user_no, created_time kyc_created_time, kyc_result, confirmed FROM dw_product.dwd_lps_user_kyc) k
        ON u.user_no=k.k_user_no
    LEFT JOIN (SELECT user_no i_user_no, MIN(created_time) iban_pass_time FROM dw_product.dwd_lps_user_iban WHERE status='PASS' GROUP BY user_no) i
        ON u.user_no=i.i_user_no
    LEFT JOIN (SELECT user_no iban_submit_user_no, MIN(iban_time) iban_submit_time FROM dw_product.dwd_lps_flow_pre WHERE iban_time IS NOT NULL GROUP BY user_no) iban_sub
        ON u.user_no=iban_sub.iban_submit_user_no
    LEFT JOIN (
        SELECT a.user_no iban_fail_user_no, a.created_time iban_fail_time
        FROM dw_product.dwd_lps_user_iban a
        INNER JOIN (
            SELECT user_no, MAX(created_time) max_ct
            FROM dw_product.dwd_lps_user_iban
            GROUP BY user_no
        ) b ON a.user_no = b.user_no AND a.created_time = b.max_ct
        WHERE a.status = 'AUTH_FAIL'
    ) iban_fail ON u.user_no = iban_fail.iban_fail_user_no
    LEFT JOIN (SELECT user_no c_user_no, MAX(created_time) c_date FROM dw_product.jet_lps_lps_flow_credit GROUP BY user_no) c
        ON k.k_user_no=c.c_user_no AND k.kyc_result='SUCCESS' AND k.confirmed='Y'
    WHERE w.utm_source IN ('facebook','fb','google')
),
expanded AS (
    SELECT b.*,'D0' `time_window`,first_exposure_date obs_start,first_exposure_date obs_end FROM base b
    UNION ALL
    SELECT b.*,'D7' `time_window`,first_exposure_date obs_start,DATE_ADD(first_exposure_date,INTERVAL 7 DAY) obs_end FROM base b WHERE DATE_ADD(first_exposure_date,INTERVAL 7 DAY)<=CURDATE()
    UNION ALL
    SELECT b.*,'Dn' `time_window`,first_exposure_date obs_start,CURDATE() obs_end FROM base b WHERE DATE_ADD(first_exposure_date,INTERVAL 7 DAY)>CURDATE() AND first_exposure_date<CURDATE()
),
metrics_mg AS (
    SELECT
        first_exposure_date `date_d`,`channel`,`referrer_group`,`time_window`,
        COUNT(DISTINCT inner_device_id) `h5_first_open_uv`,
        COUNT(DISTINCT IF(u_date BETWEEN obs_start AND obs_end,user_no,NULL)) `reg_uv`,
        ROUND(IFNULL(COUNT(DISTINCT IF(u_date BETWEEN obs_start AND obs_end,user_no,NULL))*100/NULLIF(COUNT(DISTINCT inner_device_id),0),0),2) `reg_rate_pct`,
        COUNT(DISTINCT IF(view_date BETWEEN obs_start AND obs_end,view_id,NULL)) `app_dl_view_uv`,
        COUNT(DISTINCT IF(click_date BETWEEN obs_start AND obs_end,click_id,NULL)) `app_dl_click_uv`,
        ROUND(IFNULL(COUNT(DISTINCT IF(click_date BETWEEN obs_start AND obs_end,click_id,NULL))*100/NULLIF(COUNT(DISTINCT IF(view_date BETWEEN obs_start AND obs_end,view_id,NULL)),0),0),2) `app_dl_ctr_pct`,
        COUNT(DISTINCT IF(login_date BETWEEN obs_start AND obs_end,l_user_no,NULL)) `app_login_uv`,
        COUNT(DISTINCT IF(kyc_date BETWEEN obs_start AND obs_end,k_user_no,NULL)) `kyc_start_uv`,
        ROUND(IFNULL(COUNT(DISTINCT IF(kyc_date BETWEEN obs_start AND obs_end,k_user_no,NULL))*100/NULLIF(COUNT(DISTINCT IF(login_date BETWEEN obs_start AND obs_end,l_user_no,NULL)),0),0),2) `kyc_start_rate_bak_pct`,
        COUNT(DISTINCT IF(kyc_date BETWEEN obs_start AND obs_end AND kyc_result='SUCCESS' AND confirmed='Y',k_user_no,NULL)) `kyc_confirm_uv`,
        ROUND(IFNULL(COUNT(DISTINCT IF(kyc_date BETWEEN obs_start AND obs_end AND kyc_result='SUCCESS' AND confirmed='Y',k_user_no,NULL))*100/NULLIF(COUNT(DISTINCT IF(kyc_date BETWEEN obs_start AND obs_end,k_user_no,NULL)),0),0),2) `kyc_confirm_rate_pct`,
        COUNT(DISTINCT IF(iban_date BETWEEN obs_start AND obs_end,i_user_no,NULL)) `iban_pass_uv`,
        COUNT(DISTINCT IF(iban_submit_date BETWEEN obs_start AND obs_end,iban_submit_user_no,NULL)) `iban_submit_uv`,
        COUNT(DISTINCT IF(iban_fail_date BETWEEN obs_start AND obs_end,iban_fail_user_no,NULL)) `iban_fail_uv`,
        COUNT(DISTINCT IF(c_date BETWEEN obs_start AND obs_end,c_user_no,NULL)) `credit_finish_uv`,
        ROUND(IFNULL(COUNT(DISTINCT IF(iban_date BETWEEN obs_start AND obs_end,i_user_no,NULL))*100/NULLIF(COUNT(DISTINCT IF(u_date BETWEEN obs_start AND obs_end,user_no,NULL)),0),0),2) `credit_finish_rate_pct`,
        ROUND(IFNULL(COUNT(DISTINCT IF(iban_date BETWEEN obs_start AND obs_end,i_user_no,NULL))*100/NULLIF(COUNT(DISTINCT inner_device_id),0),0),2) `open_credit_finish_rate_pct`
    FROM expanded WHERE `channel` IS NOT NULL
    GROUP BY `date_d`,`channel`,`referrer_group`,`time_window`
),
metrics_all AS (
    SELECT
        `date_d`,'All' `channel`,`referrer_group`,`time_window`,
        SUM(`h5_first_open_uv`),SUM(`reg_uv`),
        ROUND(IFNULL(SUM(`reg_uv`)*100/NULLIF(SUM(`h5_first_open_uv`),0),0),2) `reg_rate_pct`,
        SUM(`app_dl_view_uv`),SUM(`app_dl_click_uv`),
        ROUND(IFNULL(SUM(`app_dl_click_uv`)*100/NULLIF(SUM(`app_dl_view_uv`),0),0),2) `app_dl_ctr_pct`,
        SUM(`app_login_uv`),SUM(`kyc_start_uv`),
        ROUND(IFNULL(SUM(`kyc_start_uv`)*100/NULLIF(SUM(`app_login_uv`),0),0),2) `kyc_start_rate_bak_pct`,
        SUM(`kyc_confirm_uv`),
        ROUND(IFNULL(SUM(`kyc_confirm_uv`)*100/NULLIF(SUM(`kyc_start_uv`),0),0),2) `kyc_confirm_rate_pct`,
        SUM(`iban_pass_uv`),SUM(`iban_submit_uv`),SUM(`iban_fail_uv`),SUM(`credit_finish_uv`),
        ROUND(IFNULL(SUM(`iban_pass_uv`)*100/NULLIF(SUM(`reg_uv`),0),0),2) `credit_finish_rate_pct`,
        ROUND(IFNULL(SUM(`iban_pass_uv`)*100/NULLIF(SUM(`h5_first_open_uv`),0),0),2) `open_credit_finish_rate_pct`
    FROM metrics_mg WHERE `channel` IN ('META','GOOGLE')
    GROUP BY `date_d`,`referrer_group`,`time_window`
),
metrics_sub AS (
    SELECT
        `date_d`,`channel`,'渠道小计' `referrer_group`,`time_window`,
        SUM(`h5_first_open_uv`),SUM(`reg_uv`),
        ROUND(IFNULL(SUM(`reg_uv`)*100/NULLIF(SUM(`h5_first_open_uv`),0),0),2) `reg_rate_pct`,
        SUM(`app_dl_view_uv`),SUM(`app_dl_click_uv`),
        ROUND(IFNULL(SUM(`app_dl_click_uv`)*100/NULLIF(SUM(`app_dl_view_uv`),0),0),2) `app_dl_ctr_pct`,
        SUM(`app_login_uv`),SUM(`kyc_start_uv`),
        ROUND(IFNULL(SUM(`kyc_start_uv`)*100/NULLIF(SUM(`app_login_uv`),0),0),2) `kyc_start_rate_bak_pct`,
        SUM(`kyc_confirm_uv`),
        ROUND(IFNULL(SUM(`kyc_confirm_uv`)*100/NULLIF(SUM(`kyc_start_uv`),0),0),2) `kyc_confirm_rate_pct`,
        SUM(`iban_pass_uv`),SUM(`iban_submit_uv`),SUM(`iban_fail_uv`),SUM(`credit_finish_uv`),
        ROUND(IFNULL(SUM(`iban_pass_uv`)*100/NULLIF(SUM(`reg_uv`),0),0),2) `credit_finish_rate_pct`,
        ROUND(IFNULL(SUM(`iban_pass_uv`)*100/NULLIF(SUM(`h5_first_open_uv`),0),0),2) `open_credit_finish_rate_pct`
    FROM metrics_mg
    GROUP BY `date_d`,`channel`,`time_window`
)
SELECT t.*,
    ROUND(`kyc_start_uv`*100/CASE WHEN `referrer_group` IN ('原版本','渠道小计') THEN NULLIF(`reg_uv`,0) ELSE `app_login_uv` END,2) `kyc_start_rate_pct`
FROM (
    SELECT
        `date_d`,`channel`,`referrer_group`,`time_window`,
        `h5_first_open_uv`,`reg_uv`,`reg_rate_pct`,
        IF(`referrer_group`='原版本',NULL,`app_dl_view_uv`) `app_dl_view_uv`,
        IF(`referrer_group`='原版本',NULL,`app_dl_click_uv`) `app_dl_click_uv`,
        IF(`referrer_group`='原版本',NULL,`app_dl_ctr_pct`) `app_dl_ctr_pct`,
        IF(`referrer_group`='原版本',NULL,`app_login_uv`) `app_login_uv`,
        `kyc_start_uv`,`kyc_start_rate_bak_pct`,`kyc_confirm_uv`,`kyc_confirm_rate_pct`,
        `iban_pass_uv`,`iban_submit_uv`,`iban_fail_uv`,`credit_finish_uv`,`credit_finish_rate_pct`,`open_credit_finish_rate_pct`
    FROM (
        SELECT * FROM metrics_mg
        UNION ALL SELECT * FROM metrics_sub
        UNION ALL SELECT * FROM metrics_all
    ) tmp
) t
ORDER BY `date_d` DESC,FIELD(`channel`,'META','GOOGLE','All'),FIELD(`referrer_group`,'A','B','原版本','渠道小计'),FIELD(`time_window`,'D0','D7','Dn');
