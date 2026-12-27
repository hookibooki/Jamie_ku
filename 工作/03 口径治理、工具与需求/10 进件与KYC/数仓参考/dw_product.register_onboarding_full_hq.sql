drop table if exists dw_product.register_onboarding_full_hq;

create table dw_product.register_onboarding_full_hq (
-- CREATE TABLE IF NOT EXISTS user_credit_detail (
    -- 注册信息
                                                        user_no                 VARCHAR(50)   COMMENT '用户编号',
                                                        reg_time                DATETIME      COMMENT '注册时间',
                                                        reg_date                DATETIME      COMMENT '注册日期',
                                                        gender                  VARCHAR(10)   COMMENT '性别',
                                                        citizenship             VARCHAR(50)   COMMENT '国籍',
                                                        res_province            VARCHAR(50)   COMMENT '居住省',
                                                        pep_flag                VARCHAR(10)   COMMENT '公众人物标记',
                                                        user_segment            VARCHAR(50)   COMMENT '客户决策分组',
                                                        client_type             VARCHAR(20)   COMMENT '设备类型',

    -- 登录信息
                                                        first_login_time        DATETIME      COMMENT '首次登录时间',
                                                        first_login_device      VARCHAR(20)   COMMENT '首次登录设备',
                                                        register_login_flag     VARCHAR(10)   COMMENT '是否注册登录 (Y/N)',
                                                        last_login_time         DATETIME      COMMENT '末次登录时间',
                                                        last_login_device       VARCHAR(20)   COMMENT '末次登录设备',

    -- 营销授权
                                                        marketing_consent_flag  VARCHAR(10)   COMMENT '是否营销授权 (Y/N)',

    -- 个人信息填写时间节点
                                                        first_enter_process_time DATETIME     COMMENT '首次进入完件流程时间',
                                                        personal_info_time      DATETIME      COMMENT '填写个人信息时间',
                                                        red_flag                VARCHAR(10)   COMMENT 'redFlag',
                                                        work_info_time          DATETIME      COMMENT '填写工作信息时间',
                                                        job_position            VARCHAR(50)   COMMENT '职业',
                                                        occupation              VARCHAR(50)   COMMENT '岗位',
                                                        seniority_work          VARCHAR(20)   COMMENT '在司年限',
                                                        family_info_time        DATETIME      COMMENT '填写家庭信息时间',
                                                        res_type                VARCHAR(50)   COMMENT '居住状态',
                                                        marital_status          VARCHAR(50)   COMMENT '婚姻状态',
                                                        num_family              VARCHAR(10)   COMMENT '家庭人数',
                                                        num_ifamily             VARCHAR(10)   COMMENT '家庭收入人数',
                                                        net_monthly_income      DECIMAL(18,2) COMMENT '手填月收入',
                                                        addr_province_abbr      VARCHAR(20)   COMMENT '手填居住省-缩写',
                                                        addr_province           VARCHAR(50)   COMMENT '手填居住省',
                                                        addr_city               VARCHAR(50)   COMMENT '手填居住市',

    -- KYC 信息
                                                        first_enter_kyc_time    DATETIME      COMMENT '首次进入kyc时间',
                                                        cie_auth_result         VARCHAR(20)   COMMENT 'CIE认证结果',
                                                        cie_auth_success_time   DATETIME      COMMENT 'CIE认证成功时间',
                                                        face_compare_result     VARCHAR(20)   COMMENT '人脸比对结果',
                                                        face_compare_success_time DATETIME    COMMENT '人脸比对成功时间',
                                                        kyc_completed_flag      VARCHAR(10)   COMMENT '是否kyc完成 (Y/N)',
                                                        kyc_passed_flag         VARCHAR(10)   COMMENT '是否kyc通过 (Y/N)',
                                                        kyc_confirmed_flag      VARCHAR(10)   COMMENT '是否kyc确认 (Y/N)',
                                                        kyc_confirm_time        DATETIME      COMMENT 'kyc确认时间',
                                                        kyc_attempt_count       INT           COMMENT 'kyc尝试次数',

    -- IBAN 信息
                                                        first_enter_iban_time   DATETIME      COMMENT '进入iban时间',
                                                        iban_success_flag       VARCHAR(10)   COMMENT 'iban是否成功 (Y/N)',
                                                        iban_success_bank       VARCHAR(50)   COMMENT 'iban成功银行',
                                                        iban_success_time       DATETIME      COMMENT 'iban成功时间',
                                                        iban_attempt_count      INT           COMMENT 'iban尝试次数',

    -- 授信流程信息
                                                        onboarding_complete_time DATETIME     COMMENT '完件时间',
                                                        apply_amount            DECIMAL(18,2) COMMENT '申请金额',
                                                        apply_term             INT            COMMENT '申请期数',
                                                        apply_interest_rate     DECIMAL(10,4) COMMENT '申请利率',
                                                        lps_reject_flag         VARCHAR(10)   COMMENT '是否授信LPS拒绝 (Y/N)',
                                                        jetcredit_score         DECIMAL(18,2) COMMENT '欧数风险评分',
                                                        compass_score           DECIMAL(18,2) COMMENT 'Compass风控评分',
                                                        compass_score_range     VARCHAR(20)   COMMENT 'Compass风控评分分区',
                                                        credit_passed_flag      VARCHAR(1)    COMMENT '是否授信通过 (Y/N)',
                                                        credit_pass_time        DATETIME      COMMENT '授信通过时间',
                                                        approved_interest_rate  DECIMAL(10,4) COMMENT '审批利率',
                                                        approved_amount         DECIMAL(18,2) COMMENT '审批额度',
                                                        customer_confirm_flag   VARCHAR(1)    COMMENT '客户是否确认额度 (Y/N)',
                                                        customer_confirm_amount DECIMAL(18,2) COMMENT '客户确认额度',
                                                        credit_reject_reasons   VARCHAR(500)  COMMENT '授信拒绝原因集'
)
    DUPLICATE KEY (user_no)
COMMENT '用户onboarding全流程明细宽表'
DISTRIBUTED BY HASH(user_no) BUCKETS 10
PROPERTIES (
    "replication_num" = "1",
    "storage_format" = "V2"
);

--------------------------------------------------------------------------------------------------------
TRUNCATE TABLE dw_product.register_onboarding_full_hq;
INSERT INTO dw_product.register_onboarding_full_hq (
                                                     user_no
                                                   , reg_time
                                                   , reg_date
                                                   , gender
                                                   , citizenship

                                                   , pep_flag
                                                   , user_segment
                                                   , client_type
                                                   , first_login_time
                                                   , first_login_device
                                                   , register_login_flag
                                                   , last_login_time
                                                   , last_login_device
                                                   , marketing_consent_flag
                                                   , first_enter_process_time
                                                   , personal_info_time
                                                   , red_flag
                                                   , work_info_time
                                                   , job_position
                                                   , occupation
                                                   , seniority_work
                                                   , family_info_time
                                                   , res_type
                                                   , marital_status
                                                   , num_family
                                                   , num_ifamily
                                                   , net_monthly_income
                                                   , addr_province_abbr
                                                   , addr_province
                                                   , addr_city
                                                   , first_enter_kyc_time
                                                   , cie_auth_result
                                                   , cie_auth_success_time
                                                   , face_compare_result
                                                   , face_compare_success_time
                                                   , kyc_completed_flag
                                                   , kyc_passed_flag
                                                   , kyc_confirmed_flag
                                                   , kyc_confirm_time
                                                   , kyc_attempt_count
                                                   , first_enter_iban_time
                                                   , iban_success_flag
                                                   , iban_success_bank
                                                   , iban_success_time
                                                   , iban_attempt_count
                                                   , onboarding_complete_time
                                                   , apply_amount
                                                   , apply_term
                                                   , apply_interest_rate
                                                   , lps_reject_flag
                                                   , jetcredit_score
                                                   , compass_score
                                                   , compass_score_range
                                                   , credit_passed_flag
                                                   , credit_pass_time
                                                   , approved_interest_rate
                                                   , approved_amount
                                                   , customer_confirm_flag
                                                   , customer_confirm_amount
                                                   , credit_confirm_time
                                                   , credit_reject_reasons
)


-- create view view_register_onboarding_full_hq as
with regis as
    (
        select * from ods_product.jet_ucs_lps_user
        where del_flag=0
-- group by 1
    )

   ,login_log as
    (select
         first_log.*
          ,last_log.login_time as last_login_time
          ,last_log.client_type as last_login_device
     from
         (
             select * from (
                               select *
                                    ,row_number() over(partition by user_no order by login_time asc) as rn
                               from ods_product.jet_ucs_lps_login_log
                               where del_flag=0
                           )a
             where rn =1
         ) first_log
             left join
         (
             select * from (
                               select *
                                    ,row_number() over(partition by user_no order by login_time desc) as rn
                               from ods_product.jet_ucs_lps_login_log
                               where del_flag=0
                           )a
             where rn =1
         ) last_log
         on first_log.user_no=last_log.user_no
    )

   ,market_consent as
    (
        select
            user_no
        from ods_product.jet_lps_lps_marketing_auth_log
        WHERE auth_item IN ('sdp', 'sdpedg')
          and is_valid='Y'
          and del_flag=0
        GROUP BY user_no
    )


   ,personal_info as
    (
        select
            user_no
             ,case
                  when res_type = '1001' then 'Renting'
                  when res_type = '1002' then 'Residing with family'
                  when res_type = '1003' then 'Residing at a third-party address'
                  when res_type = '1004' then 'Homeowner with mortgage'
                  when res_type = '1005' then 'Homeowner without mortgage'
                  else 'other'
            end as res_type
             ,case
                  when marital_status = '2001' then 'Celibate'
                  when marital_status = '2002' then 'Unmarried Partners'
                  when marital_status = '2003' then 'Married'
                  when marital_status = '2004' then 'Divorced'
                  when marital_status = '2005' then 'Separated'
                  when marital_status = '2006' then 'Widow/Widower'
                  else 'other'
            end as marital_status
             ,case
                  when num_family = '3001' then '1'
                  when num_family = '3002' then '2'
                  when num_family = '3003' then '3'
                  when num_family = '3004' then '>=4'
                  else 'other'
            end as num_family
             ,case
                  when num_ifamily = '4001' then '0'
                  when num_ifamily = '4002' then '1'
                  when num_ifamily = '4003' then '2'
                  when num_ifamily = '4004' then '>=3'
                  else 'other'
            end as num_ifamily
             ,addr_province
             ,addr_province_name
             ,addr_city
             ,case
                  when job_position = '5001' then  '雇员'
                  when job_position = '5002' then  '个体经营者'
                  when job_position = '5003' then  '临时工作者'
                  when job_position = '5004' then  '季节性工作者'
                  when job_position = '5005' then  '家庭主妇/主夫'
                  when job_position = '5006' then  '退休人员'
                  when job_position = '5007' then  '学生'
                  when job_position = '5008' then  '家庭助理/护理员'
                  when job_position = '5009' then  '无收入者'
                  else 'other'
            end as job_position
             ,case
                  when occupation = '6001' then '公务员'
                  when occupation = '6002' then '私营部门雇员 长期合同'
                  when occupation = '6003' then '私营部门雇员 固定期限合同'
                  when occupation = '6004' then '私营部门工人 长期合同 - 09'
                  when occupation = '6005' then '私营部门工人 固定期限合同 - 09'
                  when occupation = '6006' then '其他'
                  else 'other'
            end as occupation
             ,case
                  when seniority_work = '7001' then '<=1 year'
                  when seniority_work = '7002' then '1-3 years'
                  when seniority_work = '7003' then '3-5 years'
                  when seniority_work = '7004' then '>5 years'
                  else 'other'
            end as seniority_work
             ,net_monthly_income
        from ods_product.jet_ucs_lps_user_ext
-- group by 1
    )


   ,personal_kyc_time as
    (
        select
            user_no
             ,min(created_time) as `首次进入完件流程时间`
             ,min(case when personal_time is not null then personal_time end) as `填写个人信息时间`
             ,min(case when work_time is not null then work_time end) as `填写工作信息时间`
             ,min(case when family_time is not null then family_time end) as `填写家庭信息时间`
             ,min(case when cie_time is not null then cie_time end) as `CIE认证时间`
             ,min(case when face_time is not null then face_time end) as `人脸认证时间`
             ,min(case when iban_time is not null then iban_time end) as `IBAN绑定时间`
        from dw_product.dwd_lps_flow_pre
        where flow_type='AP'
          and del_flag=0
        group by 1
    )

   ,kyc as
    (
        select
            user_no
             ,min(created_time) as `首次进入kyc时间`
             ,min(case when cert_auth_result='OK' then id_auth_time end) as `CIE认证成功时间`
             ,max(case when cert_auth_result='OK' then 'OK' when cert_auth_result='KO' then 'KO' end) as `CIE认证结果`
             ,min(case when face_comparison_result='OK' then face_auth_time end) as `人脸比对成功时间`
             ,max(case when face_comparison_result='OK' then 'OK' when face_comparison_result='KO' then 'KO' end) as `人脸比对结果`
             ,max(case when kyc_status='COMPLETED' then 'Y' else 'N' end) as `是否kyc完成`
             ,max(case when kyc_result='SUCCESS' then 'Y' else 'N' end) as `是否kyc通过`
             ,max(case when confirmed='Y' then 'Y' else 'N' end) as `是否kyc确认`
             ,min(case when kyc_status='COMPLETED' and kyc_result='SUCCESS' and confirmed='Y' then updated_time end) as `kyc确认时间`
             ,count(1) as `kyc尝试次数`
        from ods_product.jet_lps_lps_user_kyc
        where scenario = 'combine'
          and del_flag=0
        group by 1
    )


   ,iban as
    (
        select user_no
             ,min(created_time) as `首次进入iban时间`
             ,max(case when status='PASS' then 'Y' else 'N' end) as `iban是否成功`
             ,max(case when status='PASS' then bank_code end) as `iban成功银行`
             ,min(case when status='PASS' then created_time end) as `iban成功时间`
             ,count(1) as `iban尝试次数`
        from ods_product.jet_lps_lps_user_iban
        where del_flag=0
        group by 1
    )


   ,flow_credit as
    (
        select a.user_no
             ,min(a.created_time) as `完件时间`
             ,max(a.apply_amount) as `申请金额`
             ,max(a.apply_term) as `申请期数`
             ,max(a.apply_tan) as `申请利率`
             ,max(case when a.reject_reason_code like '%B0%' then 1 else 0 end) as `是否授信LPS拒绝`
             ,max(a.jetcredit_score) as `欧数风险评分`
             ,max(b.risk_score) as `Compass风控评分`
             ,max(b.risk_score_card) as `Compass风控评分分区`
             ,max(case when a.credit_status='A' then 'Y' else 'N' end) as `是否授信通过`
             ,min(case when a.credit_status='A' then a.updated_time end) as `授信通过时间`
             ,max(case when a.credit_status='A' then a.credit_tan end) as `审批利率`
             ,max(case when a.credit_status='A' then a.credit_line end) as `审批额度`
             ,max(case when a.credit_status='A' and a.credit_comfirm_status='Y' then 'Y' else 'N' end) as `客户是否确认额度`
             ,max(case when a.credit_status='A' and a.credit_comfirm_status='Y' then a.credit_confirm_amount end) as `客户确认额度`
             ,min(case when a.credit_status='A' and a.credit_comfirm_status='Y' then a.credit_comfirm_time end) as `确认额度时间`
             ,concat_ws('/', collect_set(a.reject_reason_code)) as `授信拒绝原因集`

        from ods_product.jet_lps_lps_flow_credit a
                 left join (select * from ods_risk.jet_apv_ap_compass_contract where biz_type='CREDIT') b
                           on a.apply_req_no=b.apply_req_no
        where a.del_flag=0
        group by 1
    )


select
    regis.user_no
     ,regis.created_time as `注册时间`
     ,date(regis.created_time) as `注册日期`
     ,regis.gender as `性别`
     ,regis.citizenship as `国籍`

     ,regis.pep_flag as `公众人物标记`
     ,regis.user_segment as `客户决策分组`
     ,regis.client_type as `设备类型`

     ,login_log.login_time as `首次登录时间`
     ,login_log.client_type as `首次登录设备`
     ,login_log.register_flag as `是否注册登录`
     ,login_log.last_login_time as `末次登录时间`
     ,login_log.last_login_device as `末次登录设备`

     ,case when market_consent.user_no is not null then 'Y' else 'N' end as `是否营销授权`

 ,personal_kyc_time.`首次进入完件流程时间`

 ,personal_kyc_time.`填写个人信息时间`

 ,regis.red_flag as `redFlag`

 ,personal_kyc_time.`填写工作信息时间`
 ,personal_info.job_position as `职业`
 ,personal_info.occupation as `岗位`
 ,personal_info.seniority_work as `在司年限`
 ,personal_kyc_time.`填写家庭信息时间`
 ,personal_info.res_type as `居住状态`
 ,personal_info.marital_status as `婚姻状态`
 ,personal_info.num_family as `家庭人数`
 ,personal_info.num_ifamily as `家庭收入人数`
 ,personal_info.net_monthly_income as `手填月收入`
 ,personal_info.addr_province as `手填居住省-缩写`
 ,personal_info.addr_province_name as `手填居住省`
 ,personal_info.addr_city as `手填居住市`

 ,kyc.`首次进入kyc时间`
 ,kyc.`CIE认证结果`
 ,kyc.`CIE认证成功时间`
 ,kyc.`人脸比对结果`
 ,kyc.`人脸比对成功时间`
 ,kyc.`是否kyc完成`
 ,kyc.`是否kyc通过`
 ,kyc.`是否kyc确认`
 ,kyc.`kyc确认时间`
 ,kyc.`kyc尝试次数`

 ,iban.`首次进入iban时间`
 ,iban.`iban是否成功`
 ,iban.`iban成功银行`
 ,iban.`iban成功时间`
 ,iban.`iban尝试次数`

 ,flow_credit.`完件时间`
 ,flow_credit.`申请金额`
 ,flow_credit.`申请期数`
 ,flow_credit.`申请利率`
 ,flow_credit.`是否授信LPS拒绝`
 ,flow_credit.`欧数风险评分`
 ,flow_credit.`Compass风控评分`
 ,flow_credit.`Compass风控评分分区`
 ,flow_credit.`是否授信通过`
 ,flow_credit.`授信通过时间`
 ,flow_credit.`审批利率`
 ,flow_credit.`审批额度`
 ,flow_credit.`客户是否确认额度`
 ,flow_credit.`客户确认额度`
 ,flow_credit.`确认额度时间`
 ,flow_credit.`授信拒绝原因集`

from regis regis

left join login_log login_log
on regis.user_no = login_log.user_no

left join market_consent market_consent
on regis.user_no=market_consent.user_no

left join personal_kyc_time personal_kyc_time
on regis.user_no=personal_kyc_time.user_no

left join personal_info personal_info
on regis.user_no=personal_info.user_no

left join kyc kyc
on regis.user_no=kyc.user_no

left join iban iban
on regis.user_no=iban.user_no

left join flow_credit flow_credit
on regis.user_no=flow_credit.user_no