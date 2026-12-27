
use datalake_s3t_catalog.dw_mysql_product;

drop table if exists datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban ;
create table datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban select * from datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban_t;


-- iban finished iban within 3days
insert into datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban(id,user_no,iban,bank_code,auth_time,seniority_bank,status,device_fingerprint,collect_req_no,outcome,inner_device_id,device_fid,created_time,updated_time,created_by,updated_by,del_flag,device_id)
SELECT t.id,user_no,iban,bank_code,auth_time,seniority_bank,status,device_fingerprint,collect_req_no,outcome,inner_device_id,device_fid,created_time,updated_time,created_by,updated_by,del_flag,device_id
FROM (
         SELECT *,
                ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY updated_time DESC) AS rn
         FROM datalake_s3t_catalog.ods_mysql_product.jet_lps_lps_user_iban
         where updated_time >= DATE_SUB(CURDATE(), INTERVAL 720 DAY)
           and status='PASS'
     ) t
WHERE rn = 1;

-- iban updated within 3days
insert into datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban(id,user_no,iban,bank_code,auth_time,seniority_bank,status,device_fingerprint,collect_req_no,outcome,inner_device_id,device_fid,created_time,updated_time,created_by,updated_by,del_flag,device_id)
SELECT t.id,user_no,iban,bank_code,auth_time,seniority_bank,status,device_fingerprint,collect_req_no,outcome,inner_device_id,device_fid,created_time,updated_time,created_by,updated_by,del_flag,device_id
FROM (
         SELECT *,
                ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY updated_time DESC) AS rn
         FROM datalake_s3t_catalog.ods_mysql_product.jet_lps_lps_user_iban
         where updated_time >= DATE_SUB(CURDATE(), INTERVAL 720 DAY)
           and iban not in(select iban from datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_iban)
     ) t
WHERE rn = 1;

