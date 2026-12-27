
use datalake_s3t_catalog.dw_mysql_product;

drop table if exists datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc ;
create table datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc select * from datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc_t;


-- onboarding finished kyc within 3days
insert into datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc(id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag, flow_type)
SELECT t.id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag,
       case when LOCATE('AP', collect_req_no)>0 then 'AP' else 'LR' end
FROM (
         SELECT *,
                ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY updated_time DESC) AS rn
         FROM datalake_s3t_catalog.ods_mysql_product.jet_lps_lps_user_kyc
         where updated_time >= DATE_SUB(CURDATE(), INTERVAL 720 DAY)
           and kyc_status='COMPLETED' and kyc_result='SUCCESS' and confirmed='Y'
           and collect_req_no like 'AP%'
     ) t
WHERE rn = 1;


-- drawdown finished kyc within 3days
insert into datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc(id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag, flow_type)
SELECT t.id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag,
       case when LOCATE('AP', collect_req_no)>0 then 'AP' else 'LR' end
FROM (
         SELECT *,
                ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY updated_time DESC) AS rn
         FROM datalake_s3t_catalog.ods_mysql_product.jet_lps_lps_user_kyc
         where updated_time >= DATE_SUB(CURDATE(), INTERVAL 720 DAY)
           and kyc_status='COMPLETED' and kyc_result='SUCCESS'
           and collect_req_no like 'LR%'
     ) t
WHERE rn = 1;


insert into datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc(id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag, flow_type)
SELECT t.id,collect_req_no,user_no,cert_type,fiscal_code,cert_image_1,cert_image_2,cert_image_merge,last_name,first_name,cert_ocr_result_json,cert_auth_result,cert_auth_result_json,id_auth_time,face_video_1,face_image_1,face_image_2,face_image_3,face_approval,face_comparison_result,face_liveness_result,face_comparison_result_json,face_auth_time,vendor,scenario,workflow_run_id,applicant_id,kyc_status,kyc_result,error_code,confirmed,cert_no,auth_report,auth_simple_report,timeline_report_id,device_id,device_fid,inner_device_id,created_time,updated_time,created_by,updated_by,del_flag,
       case when LOCATE('AP', collect_req_no)>0 then 'AP' else 'LR' end
FROM (
         SELECT *,
                ROW_NUMBER() OVER (PARTITION BY user_no ORDER BY updated_time DESC) AS rn
         FROM datalake_s3t_catalog.ods_mysql_product.jet_lps_lps_user_kyc
         where updated_time >= DATE_SUB(CURDATE(), INTERVAL 720 DAY)
           and user_no not in(select user_no from datalake_s3t_catalog.dw_mysql_product.dwd_lps_user_kyc)
     ) t
WHERE rn = 1;
