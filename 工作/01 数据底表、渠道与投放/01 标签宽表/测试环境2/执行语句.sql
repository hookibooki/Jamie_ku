-- 环境2/标签宽表：2026-12-01，按本环境可用源表部署；不是一键脚本，分段选中执行。
-- 本环境具备补件源表，保留完整OB补件状态和INT天数。
-- 两个模型新字段固定为score_credit_apply_all_Level_v1、score_credit_apply_all_Score_v1，仅score_credit_apply_all/v1，等级/分数缺失均-1。
-- 等级VARCHAR(1024)，分数DECIMAL(18,8)，本轮仅调整字段及缺失值规则，不改变旧风险评分字段。
-- A先查实时进度；不能根据昨日截图判断。生产/环境1虽都叫dw_product，必须连接对应实例。
-- 暂停主工作流并等待运行实例结束。已有字段不重复ADD；旧名改名/分数首次ADD二选一。
-- 执行顺序：A检查 -> B仅建缺失DWD -> C按A2逐表改名/加分数 -> D目标属性/注释及OB缺列 -> E结构验收。
-- E通过后，将当前prepare、dwd、insert、refresh四个文件分别替换到本环境对应海豚节点并发布。
-- 发布完成后再执行G1计数、G2历史入队，随后按原DAG跑完整主流程（至少prepare→DWD→insert）；H回源验收。
-- 文件改好≠数据库迁移/海豚发布/历史回填已完成。不要重跑主表CREATE或全量初始化。
-- 宽表和模型DWD旧5个模型列可先保留，下面F为可选清理。
-- DWD模型INSERT OVERWRITE显式指定三列，兼容保留旧列；这些废弃列不再维护，覆盖时可能回到默认值，不得继续消费。
-- 若有下游仍依赖旧字段，应先协调；改名报依赖错误就停止，不通过删除对象绕过。
-- 属性检查若发现非预期类型、默认值、新旧同名两份、或补件legacy中间态，先停止，不盲目MODIFY/覆盖。
-- KYC认证取最新及其他既定字段表达式保持当前文件口径，本次只撤除不可用补件依赖并调整模型字段名。

-- A1. 实时结构：先确认主表存在；模型DWD可由B首次建立。SHOW不可用时可执行本查询。
SELECT table_name,column_name,data_type,character_maximum_length,numeric_precision,numeric_scale,column_default,is_nullable,column_comment
FROM information_schema.columns
WHERE table_schema='dw_product_stg2'
  AND table_name IN ('dws_product_user_tag_wide','dwd_product_user_tag_market_level')
  AND (column_name LIKE '%_level' OR LOWER(column_name) IN ('score_credit_apply_all_level_v1','score_credit_apply_all_score_v1','score_credit_apply_all_score')
       OR column_name LIKE 'ob_supplement%')
ORDER BY table_name,ordinal_position;

-- A2. 四个模型列的下一步：RENAME执行对应改名；ADD_NEW_SCORE执行加列；SKIP跳过；任何STOP先核对。
WITH wanted AS (
SELECT 'dws_product_user_tag_wide' AS table_name,'score_credit_apply_all_level' AS old_name,'score_credit_apply_all_Level_v1' AS new_name,'LEVEL' AS field_kind
UNION ALL
SELECT 'dws_product_user_tag_wide' AS table_name,'score_credit_apply_all_score' AS old_name,'score_credit_apply_all_Score_v1' AS new_name,'SCORE' AS field_kind
UNION ALL
SELECT 'dwd_product_user_tag_market_level' AS table_name,'score_credit_apply_all_level' AS old_name,'score_credit_apply_all_Level_v1' AS new_name,'LEVEL' AS field_kind
UNION ALL
SELECT 'dwd_product_user_tag_market_level' AS table_name,'score_credit_apply_all_score' AS old_name,'score_credit_apply_all_Score_v1' AS new_name,'SCORE' AS field_kind
)
SELECT w.table_name,w.old_name,w.new_name,
       MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.old_name) THEN 1 ELSE 0 END) AS old_exists,
       MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.new_name) THEN 1 ELSE 0 END) AS new_exists,
       CASE WHEN bt.table_name IS NULL THEN 'TABLE_MISSING_CHECK_B'
            WHEN MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.old_name) THEN 1 ELSE 0 END)=1
             AND MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.new_name) THEN 1 ELSE 0 END)=1 THEN 'STOP_BOTH_NAMES_EXIST'
            WHEN MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.new_name) THEN 1 ELSE 0 END)=1 THEN 'SKIP_ALREADY_RENAMED'
            WHEN MAX(CASE WHEN LOWER(c.column_name)=LOWER(w.old_name) THEN 1 ELSE 0 END)=1 THEN 'RENAME_OLD_COLUMN'
            WHEN w.field_kind='SCORE' THEN 'ADD_NEW_SCORE'
            ELSE 'STOP_LEVEL_MISSING' END AS next_action
FROM wanted w
LEFT JOIN information_schema.tables bt ON bt.table_schema='dw_product_stg2' AND bt.table_name=w.table_name
LEFT JOIN information_schema.columns c ON c.table_schema='dw_product_stg2' AND c.table_name=w.table_name
 AND LOWER(c.column_name) IN (LOWER(w.old_name),LOWER(w.new_name))
GROUP BY w.table_name,w.old_name,w.new_name,w.field_kind,bt.table_name
ORDER BY w.table_name,w.field_kind;

-- A3. 模型源字段检查；不把model_code改成新字段名。需要model_version/MarketLevel/MarketScore的feature_value。
SELECT column_name,data_type
FROM information_schema.columns
WHERE table_schema='ods_market_stg2' AND table_name='jet_mos_mos_user_model_feature'
  AND column_name IN ('user_no','model_code','model_version','feature_key','feature_value','created_time','updated_time','id','del_flag')
ORDER BY ordinal_position;

-- A4. 仅环境2检查补件源表；关键列缺失先同步源表。
SELECT column_name,data_type FROM information_schema.columns
WHERE table_schema='ods_product_stg2' AND table_name='jet_lps_lps_flow_credit_supplement'
ORDER BY ordinal_position;
-- 旧day为VARCHAR或有公开start/legacy列时先停止；此文件不猜测/覆盖未知旧数据。
SELECT column_name,data_type FROM information_schema.columns
WHERE table_schema='dw_product_stg2' AND table_name='dws_product_user_tag_wide'
  AND column_name IN ('ob_supplement_day','ob_supplement_start_time','ob_supplement_day_legacy_20261130');

-- B. 主表不在此重建；以下只在DWD缺失时创建，已存在表不会被重建或修正结构。
CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_market_level (
    user_no VARCHAR(64) NOT NULL,
    `score_credit_apply_all_Level_v1` VARCHAR(1024) NULL DEFAULT "" COMMENT "模型score_credit_apply_all的MarketLevel：仅v1有效记录按更新时间、创建时间、id倒序取最新；NULL或空字符串由ETL填-1，不回退旧值",
    `score_credit_apply_all_Score_v1` DECIMAL(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1"
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_kyc_latest (
    user_no VARCHAR(64) NOT NULL,
    cert_auth_result VARCHAR(64) NULL COMMENT '最新有效combine记录的证件结果，保留源NULL',
    face_comparison_result VARCHAR(64) NULL COMMENT '最新有效combine记录的人脸结果，保留源NULL'
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

CREATE TABLE IF NOT EXISTS dw_product_stg2.dwd_product_user_tag_ob_supplement (
    user_no VARCHAR(64) NOT NULL,
    apply_req_no VARCHAR(128) NULL,
    credit_status VARCHAR(32) NULL,
    supplement_status VARCHAR(16) NULL,
    start_time DATETIME NULL,
    expire_time DATETIME NULL COMMENT '内部截止判断使用，不新增到标签宽表'
) ENGINE=OLAP
UNIQUE KEY(user_no)
DISTRIBUTED BY HASH(user_no) BUCKETS AUTO
PROPERTIES (
    "replication_allocation" = "tag.location.default: 1",
    "enable_unique_key_merge_on_write" = "true"
);

-- B完成后重跑A2，TABLE_MISSING项应转为SKIP；再选中C中需要的语句。

-- C. 逐表按A2选择执行：已经改名的跳过，缺分数才ADD，不能把本节整段全选执行。
-- dws_product_user_tag_wide 等级：仅A2显示RENAME_OLD_COLUMN时执行；已是新名则跳过。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
RENAME COLUMN `score_credit_apply_all_level` `score_credit_apply_all_Level_v1`;

-- dws_product_user_tag_wide 分数：仅A2显示RENAME_OLD_COLUMN时执行；已是新名则跳过。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
RENAME COLUMN `score_credit_apply_all_score` `score_credit_apply_all_Score_v1`;

-- 同一分数列若A2显示ADD_NEW_SCORE，执行这一条；与上一条RENAME二选一，不能都执行。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
ADD COLUMN `score_credit_apply_all_Score_v1` decimal(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1" AFTER `score_credit_apply_all_Level_v1`;

-- dwd_product_user_tag_market_level 等级：仅A2显示RENAME_OLD_COLUMN时执行；已是新名则跳过。
ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level
RENAME COLUMN `score_credit_apply_all_level` `score_credit_apply_all_Level_v1`;

-- dwd_product_user_tag_market_level 分数：仅A2显示RENAME_OLD_COLUMN时执行；已是新名则跳过。
ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level
RENAME COLUMN `score_credit_apply_all_score` `score_credit_apply_all_Score_v1`;

-- 同一分数列若A2显示ADD_NEW_SCORE，执行这一条；与上一条RENAME二选一，不能都执行。
ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level
ADD COLUMN `score_credit_apply_all_Score_v1` decimal(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1" AFTER `score_credit_apply_all_Level_v1`;

-- D1. C完成后，只有当前类型/默认值与目标相同时才运行以下注释同步；否则停止核对。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
MODIFY COLUMN `score_credit_apply_all_Level_v1` varchar(1024) NULL DEFAULT "" COMMENT "模型score_credit_apply_all的MarketLevel：仅v1有效记录按更新时间、创建时间、id倒序取最新；NULL或空字符串由ETL填-1，不回退旧值";

ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
MODIFY COLUMN `score_credit_apply_all_Score_v1` decimal(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1";

ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level
MODIFY COLUMN `score_credit_apply_all_Level_v1` varchar(1024) NULL DEFAULT "" COMMENT "模型score_credit_apply_all的MarketLevel：仅v1有效记录按更新时间、创建时间、id倒序取最新；NULL或空字符串由ETL填-1，不回退旧值";

ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level
MODIFY COLUMN `score_credit_apply_all_Score_v1` decimal(18,8) NULL DEFAULT "-1" COMMENT "模型score_credit_apply_all的MarketScore：仅v1有效最新feature_value，DECIMAL(18,8)；缺失、空或不可转数值时取-1";
-- D2. 仅环境2：A中缺哪列才执行对应ADD；已存在且day为INT则跳过ADD。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
ADD COLUMN `ob_supplement_status` varchar(64) NULL DEFAULT "" COMMENT "OB补件状态：直接取源表status；WAITING是未补件 / SUCCESS是已补件 / TIMEOUT是超时未处理 / CLOSED是未补件（超限拒绝）；缺失或NULL取空字符串" AFTER `score_credit_apply_all_Score_v1`;

ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
ADD COLUMN `ob_supplement_day` int NULL COMMENT "补件可触达自然日天数：意大利时间按补件记录创建日期起算0至7；非可触达状态取NULL，0表示当天" AFTER `ob_supplement_status`;

-- 若状态列已存在且类型/默认值相同，可只更新注释；不改源status的值。
ALTER TABLE dw_product_stg2.dws_product_user_tag_wide
MODIFY COLUMN `ob_supplement_status` varchar(64) NULL DEFAULT "" COMMENT "OB补件状态：直接取源表status；WAITING是未补件 / SUCCESS是已补件 / TIMEOUT是超时未处理 / CLOSED是未补件（超限拒绝）；缺失或NULL取空字符串";

-- E. 必需目标列检查：缺失列表应为0行；物理表可以额外保留F中废弃列，不强制删除。
WITH required_columns AS (
SELECT 'user_no' AS column_name UNION ALL
SELECT 'age' AS column_name UNION ALL
SELECT 'gender' AS column_name UNION ALL
SELECT 'marital_status' AS column_name UNION ALL
SELECT 'occupation' AS column_name UNION ALL
SELECT 'job_position' AS column_name UNION ALL
SELECT 'monthly_income' AS column_name UNION ALL
SELECT 'reg_utm_source' AS column_name UNION ALL
SELECT 'reg_client_type' AS column_name UNION ALL
SELECT 'comp_utm_source' AS column_name UNION ALL
SELECT 'comp_client_type' AS column_name UNION ALL
SELECT 'referrer_group' AS column_name UNION ALL
SELECT 'phone_type' AS column_name UNION ALL
SELECT 'reg_time' AS column_name UNION ALL
SELECT 'kyc_start_time' AS column_name UNION ALL
SELECT 'comp_time' AS column_name UNION ALL
SELECT 'reg_to_comp_minutes' AS column_name UNION ALL
SELECT 'reg_to_comp_day' AS column_name UNION ALL
SELECT 'reg_to_kyc_minutes' AS column_name UNION ALL
SELECT 'kyc_to_comp_minutes' AS column_name UNION ALL
SELECT 'credit_to_loan_minutes' AS column_name UNION ALL
SELECT 'reg_to_now_days' AS column_name UNION ALL
SELECT 'kyc_to_now_days' AS column_name UNION ALL
SELECT 'is_auth_agree' AS column_name UNION ALL
SELECT 'personal_time_status' AS column_name UNION ALL
SELECT 'work_time_status' AS column_name UNION ALL
SELECT 'family_time_status' AS column_name UNION ALL
SELECT 'is_cert_start' AS column_name UNION ALL
SELECT 'is_cert_comp' AS column_name UNION ALL
SELECT 'cert_auth_result' AS column_name UNION ALL
SELECT 'is_face_start' AS column_name UNION ALL
SELECT 'face_comparison_result' AS column_name UNION ALL
SELECT 'is_kyc_completed' AS column_name UNION ALL
SELECT 'is_kyc_success' AS column_name UNION ALL
SELECT 'is_kyc_confirmed' AS column_name UNION ALL
SELECT 'is_iban_no_start' AS column_name UNION ALL
SELECT 'is_iban_no_pass' AS column_name UNION ALL
SELECT 'is_iban_comp' AS column_name UNION ALL
SELECT 'red_flag' AS column_name UNION ALL
SELECT 'credit_status' AS column_name UNION ALL
SELECT 'apply_amount' AS column_name UNION ALL
SELECT 'credit_line' AS column_name UNION ALL
SELECT 'credit_confirm_amount' AS column_name UNION ALL
SELECT 'available_amount' AS column_name UNION ALL
SELECT 'frozen_amount' AS column_name UNION ALL
SELECT 'credit_utilization_rate' AS column_name UNION ALL
SELECT 'credit_apply_cmp' AS column_name UNION ALL
SELECT 'confirm_apply_cmp' AS column_name UNION ALL
SELECT 'custGroup_new_JC' AS column_name UNION ALL
SELECT 'risk_score_CM' AS column_name UNION ALL
SELECT 'scoreBackup_JC' AS column_name UNION ALL
SELECT 'credit_pass_time' AS column_name UNION ALL
SELECT 'credit_reject_time' AS column_name UNION ALL
SELECT 'credit_pass_days' AS column_name UNION ALL
SELECT 'credit_to_loanstart_minutes' AS column_name UNION ALL
SELECT 'credit_to_loanstart_day' AS column_name UNION ALL
SELECT 'confirm_to_loan_start_minutes' AS column_name UNION ALL
SELECT 'confirm_to_loan_start_day' AS column_name UNION ALL
SELECT 'credit_to_sign_day' AS column_name UNION ALL
SELECT 'credit_to_loanrisk_minutes' AS column_name UNION ALL
SELECT 'current_loan_status' AS column_name UNION ALL
SELECT 'is_ban_restrict' AS column_name UNION ALL
SELECT 'first_sign_amount' AS column_name UNION ALL
SELECT 'loan_sign_num' AS column_name UNION ALL
SELECT 'app_open_time_latest' AS column_name UNION ALL
SELECT 'loan_start_time' AS column_name UNION ALL
SELECT 'loan_risk_time' AS column_name UNION ALL
SELECT 'loan_risk_appr_time' AS column_name UNION ALL
SELECT 'loan_risk_appr_result' AS column_name UNION ALL
SELECT 'loan_sign_time' AS column_name UNION ALL
SELECT 'is_need' AS column_name UNION ALL
SELECT 'is_start' AS column_name UNION ALL
SELECT 'is_submit' AS column_name UNION ALL
SELECT 'is_pass' AS column_name UNION ALL
SELECT 'ob_start' AS column_name UNION ALL
SELECT 'ob_submit' AS column_name UNION ALL
SELECT 'ob_pass' AS column_name UNION ALL
SELECT 'app_open_cnt_7d' AS column_name UNION ALL
SELECT 'app_open_cnt_15d' AS column_name UNION ALL
SELECT 'outbound_call_state' AS column_name UNION ALL
SELECT 'etl_update_time' AS column_name UNION ALL
SELECT 'score_credit_apply_all_Level_v1' AS column_name UNION ALL
SELECT 'score_credit_apply_all_Score_v1' AS column_name UNION ALL
SELECT 'ob_supplement_status' AS column_name UNION ALL
SELECT 'ob_supplement_day' AS column_name
)
SELECT r.column_name AS missing_required_column
FROM required_columns r LEFT JOIN information_schema.columns c
 ON c.table_schema='dw_product_stg2' AND c.table_name='dws_product_user_tag_wide' AND c.column_name=r.column_name
WHERE c.column_name IS NULL;

-- 对照C/D确认新名存在、旧名已改；等级varchar1024/默认空串，score decimal18,8/默认-1，均允许NULL。
SELECT table_name,column_name,data_type,character_maximum_length,numeric_precision,numeric_scale,column_default,is_nullable
FROM information_schema.columns
WHERE table_schema='dw_product_stg2' AND table_name IN ('dws_product_user_tag_wide','dwd_product_user_tag_market_level')
  AND LOWER(column_name) IN ('score_credit_apply_all_level_v1','score_credit_apply_all_score_v1','score_credit_apply_all_level','score_credit_apply_all_score')
ORDER BY table_name,ordinal_position;

-- 【穿插执行点】E通过后才发布本环境5分钟prepare.sql、5分钟dwd.sql、5分钟insert.sql、5分钟refresh.sql。
-- 若已发布也需确认海豚节点正文已使用两个_v1新字段名；旧节点不能在改名后继续运行。
-- 原delete及独立app_event/onfido调度不改。回填前确认版本一致，不只改本地文件。

-- F. 可选清理：默认注释，不影响新版显式列名写入。只对A中仍存在的旧列逐条执行。
-- 确认无下游依赖且有回源/备份恢复方案后才取消对应行注释。
-- ALTER TABLE dw_product_stg2.dws_product_user_tag_wide DROP COLUMN `model_ato_loanamt_all_level`;
-- ALTER TABLE dw_product_stg2.dws_product_user_tag_wide DROP COLUMN `model_ato_loanamt_google_level`;
-- ALTER TABLE dw_product_stg2.dws_product_user_tag_wide DROP COLUMN `model_ato_loanamt_meta_level`;
-- ALTER TABLE dw_product_stg2.dws_product_user_tag_wide DROP COLUMN `score_credit_apply_google_level`;
-- ALTER TABLE dw_product_stg2.dws_product_user_tag_wide DROP COLUMN `score_credit_apply_meta_level`;
-- ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level DROP COLUMN `model_ato_loanamt_all_level`;
-- ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level DROP COLUMN `model_ato_loanamt_google_level`;
-- ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level DROP COLUMN `model_ato_loanamt_meta_level`;
-- ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level DROP COLUMN `score_credit_apply_google_level`;
-- ALTER TABLE dw_product_stg2.dwd_product_user_tag_market_level DROP COLUMN `score_credit_apply_meta_level`;

-- G. 结构迁移与工作流发布之后的数据回填（G2是写操作，必须先看G1人数）。
-- G1. 历史回填计数（只读），包括无模型记录的有效宽表用户，以便等级也统一补成-1。
-- 人数可能较多，低峰分批入队；已有近24小时队列的用户由新版流程重算，不需要重复入队。
WITH repair_users AS (
    SELECT DISTINCT u.user_no
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no=w.user_no
    WHERE u.del_flag=0
      AND NOT EXISTS (
          SELECT 1 FROM dw_product_stg2.stg_product_user_tag_changed_user q
          WHERE q.user_no=u.user_no AND q.batch_time>=DATE_SUB(NOW(),INTERVAL 24 HOUR)
      )
)
SELECT COUNT(*) AS users_to_enqueue FROM repair_users;

-- G2. 历史入队（写操作）；先看人数再单独执行，不重跑全量初始化。
INSERT INTO dw_product_stg2.stg_product_user_tag_changed_user(user_no,batch_time)
WITH repair_users AS (
    SELECT DISTINCT u.user_no
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no=w.user_no
    WHERE u.del_flag=0
      AND NOT EXISTS (
          SELECT 1 FROM dw_product_stg2.stg_product_user_tag_changed_user q
          WHERE q.user_no=u.user_no AND q.batch_time>=DATE_SUB(NOW(),INTERVAL 24 HOUR)
      )
)
SELECT user_no,NOW() AS batch_time FROM repair_users;


-- H1. 完整新版流程成功后回源校验（只读）；先EXPLAIN或限定base_users用户，checked_users=0不算通过。
WITH base_users AS (
    SELECT u.user_no FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no=w.user_no
    WHERE u.del_flag=0
),
-- 仅保留score_credit_apply_all/v1；等级与分数各按feature_key取最新，NULL不回退。
market_level_ranked AS (
    SELECT f.user_no,f.feature_key,f.feature_value,
           ROW_NUMBER() OVER (
               PARTITION BY f.user_no,f.feature_key
               ORDER BY COALESCE(f.updated_time,f.created_time) DESC,
                        f.created_time DESC,f.id DESC
           ) AS rn
    FROM ods_market_stg2.jet_mos_mos_user_model_feature f
    INNER JOIN base_users b ON f.user_no=b.user_no
    WHERE f.model_code='score_credit_apply_all'
      AND f.model_version='v1'
      AND f.feature_key IN ('MarketLevel','MarketScore')
      AND f.del_flag=0
),
-- rn=1后每个键只有一条；MAX仅负责将两个feature_key转为两个字段。
market_level_values AS (
    SELECT user_no,
           MAX(CASE WHEN feature_key='MarketLevel' THEN feature_value END) AS level_value,
           MAX(CASE WHEN feature_key='MarketScore' THEN feature_value END) AS score_value
    FROM market_level_ranked WHERE rn=1 GROUP BY user_no
),
market_level_one AS (
    SELECT user_no,
           COALESCE(NULLIF(TRIM(level_value),''),'-1') AS score_credit_apply_all_Level_v1,
           COALESCE(TRY_CAST(NULLIF(TRIM(score_value),'') AS DECIMAL(18,8)),CAST(-1 AS DECIMAL(18,8))) AS score_credit_apply_all_Score_v1
    FROM market_level_values
)
SELECT COUNT(*) AS checked_users,
       SUM(CASE WHEN w.score_credit_apply_all_Level_v1 <=> COALESCE(ml.score_credit_apply_all_Level_v1,'-1') THEN 0 ELSE 1 END) AS level_diff,
       SUM(CASE WHEN w.score_credit_apply_all_Score_v1 <=> COALESCE(ml.score_credit_apply_all_Score_v1,CAST(-1 AS DECIMAL(18,8))) THEN 0 ELSE 1 END) AS score_diff
FROM base_users b
INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON b.user_no=w.user_no
LEFT JOIN market_level_one ml ON b.user_no=ml.user_no;

-- H2. 质量检查：最新MarketScore非空但无法转换数值的条数，不应默默把异常当作缺失。
WITH base_users AS (
    SELECT u.user_no FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no=w.user_no
    WHERE u.del_flag=0
),
-- 仅保留score_credit_apply_all/v1；等级与分数各按feature_key取最新，NULL不回退。
market_level_ranked AS (
    SELECT f.user_no,f.feature_key,f.feature_value,
           ROW_NUMBER() OVER (
               PARTITION BY f.user_no,f.feature_key
               ORDER BY COALESCE(f.updated_time,f.created_time) DESC,
                        f.created_time DESC,f.id DESC
           ) AS rn
    FROM ods_market_stg2.jet_mos_mos_user_model_feature f
    INNER JOIN base_users b ON f.user_no=b.user_no
    WHERE f.model_code='score_credit_apply_all'
      AND f.model_version='v1'
      AND f.feature_key IN ('MarketLevel','MarketScore')
      AND f.del_flag=0
),
-- rn=1后每个键只有一条；MAX仅负责将两个feature_key转为两个字段。
market_level_values AS (
    SELECT user_no,
           MAX(CASE WHEN feature_key='MarketLevel' THEN feature_value END) AS level_value,
           MAX(CASE WHEN feature_key='MarketScore' THEN feature_value END) AS score_value
    FROM market_level_ranked WHERE rn=1 GROUP BY user_no
),
market_level_one AS (
    SELECT user_no,
           COALESCE(NULLIF(TRIM(level_value),''),'-1') AS score_credit_apply_all_Level_v1,
           COALESCE(TRY_CAST(NULLIF(TRIM(score_value),'') AS DECIMAL(18,8)),CAST(-1 AS DECIMAL(18,8))) AS score_credit_apply_all_Score_v1
    FROM market_level_values
)
SELECT COUNT(*) AS invalid_latest_score_rows
FROM market_level_ranked
WHERE rn=1 AND feature_key='MarketScore'
  AND NULLIF(TRIM(feature_value),'') IS NOT NULL
  AND TRY_CAST(NULLIF(TRIM(feature_value),'') AS DECIMAL(18,8)) IS NULL;

-- H3. 完整新版主流程成功后回源核对（只读）；时区Europe/Rome，checked_users=0不算通过。
-- 全用户核对可能较重，先EXPLAIN或在base_users限定user_no。
WITH base_users AS (
    SELECT u.user_no,u.created_time AS reg_time
    FROM ods_product_stg2.jet_ucs_lps_user u
    INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON u.user_no=w.user_no
    WHERE u.del_flag=0
),
obs_credit_ranked AS (
    SELECT c.user_no, c.apply_req_no, c.credit_status,
           ROW_NUMBER() OVER (
               PARTITION BY c.user_no
               ORDER BY COALESCE(c.updated_time, c.appr_finished_time, c.created_time) DESC,
                        c.created_time DESC, c.apply_req_no DESC
           ) AS rn
    FROM ods_product_stg2.jet_lps_lps_flow_credit c
    INNER JOIN base_users b
        ON c.user_no = b.user_no AND c.created_time >= b.reg_time
),
obs_ranked AS (
    SELECT s.user_no, s.apply_req_no, c.credit_status,
           s.status AS supplement_status,
           s.created_time AS start_time, s.expire_time,
           ROW_NUMBER() OVER (
               PARTITION BY s.user_no
               ORDER BY COALESCE(s.updated_time, s.created_time) DESC, s.id DESC
           ) AS rn
    FROM ods_product_stg2.jet_lps_lps_flow_credit_supplement s
    INNER JOIN obs_credit_ranked c
        ON s.user_no = c.user_no AND s.apply_req_no = c.apply_req_no AND c.rn = 1
    WHERE s.del_flag = 0 AND s.supplement_type = 'OB'
),
ob_supplement_one AS (
    SELECT user_no, apply_req_no, credit_status, supplement_status, start_time, expire_time
    FROM obs_ranked
    WHERE rn = 1
),
expected AS (
SELECT b.user_no,
           COALESCE(os.supplement_status, '') AS ob_supplement_status,
           CASE
        WHEN os.supplement_status = 'WAITING'
         AND os.credit_status = 'S'
         AND NOW() >= os.start_time
         AND NOW() < os.expire_time
         AND DATEDIFF(CURDATE(), DATE(os.start_time)) BETWEEN 0 AND 7
        THEN CAST(DATEDIFF(CURDATE(), DATE(os.start_time)) AS INT)
        ELSE NULL
    END AS ob_supplement_day
    FROM base_users b
    LEFT JOIN ob_supplement_one os ON b.user_no = os.user_no
)
SELECT COUNT(*) AS checked_users,
       SUM(CASE WHEN w.ob_supplement_status <=> e.ob_supplement_status THEN 0 ELSE 1 END) AS status_diff,
       SUM(CASE WHEN w.ob_supplement_day <=> e.ob_supplement_day THEN 0 ELSE 1 END) AS day_diff
FROM expected e INNER JOIN dw_product_stg2.dws_product_user_tag_wide w ON e.user_no=w.user_no;
