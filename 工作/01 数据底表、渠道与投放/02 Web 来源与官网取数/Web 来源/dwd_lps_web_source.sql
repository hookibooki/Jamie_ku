INSERT OVERWRITE TABLE dw_product.dwd_lps_web_source
(
    id,user_no,device_id,inner_device_id,device_fid,
    utm_source,utm_medium,utm_campaign,utm_term,utm_content,utm_id,
    click_id,gbraid,wbraid,referrer,scene,install_version,
    referrer_click_time,app_install_time,user_agent,
    created_time,updated_time,created_by,updated_by,del_flag,
    client_type,utm_group,utm_account_id,dt,referrer_group,utm_source_new
)
SELECT 
    t.id,COALESCE(t.registered_user_no, t.user_no) AS user_no,t.device_id,t.inner_device_id,t.device_fid,
    t.utm_source,t.utm_medium,t.utm_campaign,t.utm_term,t.utm_content,t.utm_id,
    t.click_id,t.gbraid,t.wbraid,t.referrer,t.scene,t.install_version,
    t.referrer_click_time,t.app_install_time,t.user_agent,
    t.created_time,t.updated_time,t.created_by,t.updated_by,t.del_flag,
    t.client_type,t.utm_group,t.utm_account_id,t.dt,
/* referrer_group：ODS字段优先，空值或OV回退原逻辑 */
CASE WHEN NULLIF(TRIM(t.referrer_group), '') IS NOT NULL
          AND UPPER(TRIM(t.referrer_group)) <> 'OV'
    THEN t.referrer_group
    ELSE COALESCE(CONCAT(
    /* 包含 entry 时增加 PC-，否则不加前缀 */
    CASE
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%entry%'
            THEN 'PC-'
        ELSE ''
    END,

    /* 页面分类 */
    CASE
        /* 来源：product/referrer_group_rules.json；先匹配 preapply，再匹配基础页。 */
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-personale-preapply%' THEN 'D1C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-rapido-preapply%' THEN 'D2C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-finanziamento-preapply%' THEN 'D3C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-piccolo-preapply%' THEN 'D4C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-3000-preapply%' THEN 'D5C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-1000-6000-preapply%' THEN 'D6C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-personale%' THEN 'D1'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-rapido%' THEN 'D2'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-finanziamento%' THEN 'D3'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-piccolo%' THEN 'D4'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-3000%' THEN 'D5'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-1000-6000%' THEN 'D6'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-veloce%'
          OR LOWER(COALESCE(t.referrer, '')) LIKE '%meta-landing%' THEN 'A'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-a-rate%'
          OR LOWER(COALESCE(t.referrer, '')) LIKE '%loan-selector-landing%' THEN 'B'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-online/prestito-breve-preapply%' THEN 'C1'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-preapply%'
          OR LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-online/preapply%' THEN 'C'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-online/richiesta-ricevuta%'
          OR LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-online/scarica-app%' THEN 'WJ'
        WHEN LOWER(COALESCE(t.referrer, '')) LIKE '%prestito-eapply%' THEN 'E'
        ELSE 'OV'
    END,

    /* 提取类似 1000-euro 的四位数字 */
    CASE
        WHEN REGEXP_EXTRACT(
            LOWER(COALESCE(t.referrer, '')),
            '(^|[^0-9])([0-9]{4})-euro',
            2
        ) <> ''
        THEN CONCAT(
            '-',
            REGEXP_EXTRACT(
                LOWER(COALESCE(t.referrer, '')),
                '(^|[^0-9])([0-9]{4})-euro',
                2
            )
        )
        ELSE ''
    END
), 'OV')
END AS referrer_group,
   CASE 
        -- GOOGLE类
        WHEN LOWER(t.utm_source) LIKE '%google%' THEN 'GOOGLE'
        -- META类
        WHEN LOWER(t.utm_source) LIKE '%facebook%' 
             OR LOWER(t.utm_source) LIKE '%fb%' 
             OR LOWER(t.utm_source) LIKE '%instagram%' 
	     OR LOWER(t.utm_source) LIKE '%ig%' THEN 'META'
        WHEN LOWER(t.utm_source) LIKE '%apple%' THEN 'APPLE'
        WHEN UPPER(t.utm_source) = 'EMAIL' THEN 'EMAIL'
        WHEN UPPER(t.utm_source) = 'PUSH' THEN 'PUSH'
        WHEN UPPER(t.utm_source) = 'SMS' THEN 'SMS'
        -- 空值、(not set)统一标记NOT SET
        WHEN LOWER(t.utm_source) = '(not set)' OR t.utm_source IS NULL OR t.utm_source = '' THEN 'NOT SET'
        WHEN LOWER(t.utm_source) = 'web' THEN 'WEB'
        -- 其余全部原值转大写输出
        ELSE UPPER(t.utm_source) 
    END AS utm_source_new
FROM (
    /* web_source：未注册按设备取最新；已注册按每个用户自己的注册时间取注册前最新。 */
    SELECT w.*,
           registration.user_no AS registered_user_no,
           ROW_NUMBER() OVER (
               PARTITION BY w.inner_device_id, registration.user_no
               ORDER BY w.created_time DESC, w.id DESC
           ) AS rn
    FROM ods_product.jet_lps_lps_web_source w
    LEFT JOIN ods_product.jet_ucs_lps_user registration
        ON w.inner_device_id = registration.inner_device_id
    WHERE w.inner_device_id IS NOT NULL
      AND w.inner_device_id <> ''
      /* 先过滤再排序；严格早于注册时间，无注册前来源时不回退到注册后。 */
      AND (registration.user_no IS NULL
           OR w.created_time < registration.created_time)
) t
WHERE t.rn = 1;
