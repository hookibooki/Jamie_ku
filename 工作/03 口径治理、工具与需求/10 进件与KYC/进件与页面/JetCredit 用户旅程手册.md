# JetCredit 用户旅程与系统分工

**2026-12-03 源码复核。** 新增浏览器 H5、App 内网页、Android/iOS、BMS、CRM、资信平台、贷款核心和埋点接收等仓库。文中页面与系统职责基于本地快照，生产版本、分流和放量以发布或运行证据为准。

从一笔贷款用到的几个编号入手。**用户号**回答“谁来了”，**进件单 AP**回答“这个人提交了什么资料、能获得多少额度”，**借款单 LR**回答“这次要借多少、签了没有、钱到了没有”。放款后再用**借据号**查这笔贷款的还款计划和状态。同一用户能回访、重试，也可能有多笔借款。

![JetCredit 用户旅程总图](用户旅程总图.png)

表格中的 ※ 表示该事件在 2026-11-19 至 11-25 的 Doris 抽查分区未检出。带源码链接的页面和触发点可追到本地版本。代码有埋点、埋点进入采集渠道、事件实际进入 Doris 是三个不同的验证环节。

## 1. 从广告入口到 App 登录

**先判运行环境。** 浏览器 H5 的预申请、下载和登录典型页面在 `h5-loan-next`，上报函数给业务事件加 `h5_`。Android `app`、iOS `ios-loan` 提供容器与原生能力，App 内一批贷款页面由 Taro 工程 `h5-loan` 渲染，业务事件用 `A_`。例如 App 工作信息页的 `A_employment_info_page_view` 就定义在 App 内网页中。排查时先按路径和实际包版本定位。 [浏览器埋点](../master/h5-loan-next/lib/firebase/logEvent.ts) · [App 内网页事件](../master/h5-loan/src/firebase/logEvent.ts) · [Android 容器](../master/app/app/src/main/java/com/eurodigitech/loan/MainFragment.java) · [iOS 容器](../master/ios-loan/packages/JetCreditH5/Sources/JetCreditH5/H5WebView.m)

以 H5 下载引导路径为例，依次看 **H5 落地 → 手机号与验证码 → 下载引导 → App 打开 → App 登录**。另一类 H5 流程会在浏览器里继续进件，直接从 App 进入的用户也可以在 App 注册。渠道、实验分组和用户已有申请状态都会影响后续页面。UCS 的 `POST /onb-flow/user-group` 能返回主流程、页面版本和保存的分组。具体线上分流及不同版本界面需要配合客户端核对。 [主流程与页面分组](../master/jet-data-knowledge/docs/wiki/domains/credit/glossary/JetCredit主流程.md)

| 顺序与页面 | 用户在做什么 | 对应前端事件 | 系统与业务判定 |
| --- | --- | --- | --- |
| 1. H5 广告落地页 | 看金额、期数，点继续 | 近期 H5 启动见 `h5_app_launch`。Doris 历史样本中有 `h5_d_landing_view` / `h5_d_landing_cta_click` 和 `h5_preapply_landing_view` / `h5_preapply_landing_continue_click`。本地源码可定位 `/prestito-online/preapply/landing` 的后两条。字典另有首页 `/` 的 `h5_landing_page_view`※ / `h5_landing_click_continue`※ | MOS 负责归因相关链路。下载分析视图用 `lps_web_source` 建首曝设备队列。启动、指定页面曝光、首次打开设备各自有不同统计范围 [预申请落地页](../master/h5-loan-next/app/prestito-online/preapply/landing/PreapplyLandingClient.tsx) |
| 2. H5 手机号页 | 填手机号并提交 | 普通登录入口 `h5_login_page_view`、`h5_phone_input_start`。活动页 `h5_activity_phone_input_complete` / `h5_activity_phone_validation_success`。普通登录页源码还定义 `h5_phone_input_submit`※ / `h5_phone_input_success`※ | UCS 处理账户和登录。手机号校验的下一步是验证码 [浏览器登录页](../master/h5-loan-next/app/login/page.tsx) |
| 3. H5 验证码页 | 获取验证码，填写或重发 | 填写 `h5_otp_input`。发送 `h5_otp_send_success` / `h5_otp_send_fail`、重发 `h5_resend_otp_click`、`h5_otp_verify_success` / `h5_otp_verify_fail` | UCS 校验 OTP，IMS 提供消息发送通道。建户看 UCS 用户主表 `created_time`，成功登录日志可用 `success_flag=1`，若同时 `register_flag=1` 可识别该次建户登录 |
| 4. H5 下载引导页 | 看到 App 下载或继续按钮 | `h5_app_download_view` → `h5_app_download_continue_click`。另见含 Scarica 命名的一组 `h5_preapply_scarica_kyc_view` / `h5_preapply_scarica_kyc_cta_click`，纳入同一漏斗前先核对页面版本 | 活动入口分版本。前两个是 11 月 26 日核验的下载视图所用事件，可定位 `/app-download`。点击后是否打开 App、完成登录，可在 App 侧各自核对 [下载页组件](../master/h5-loan-next/app/app-download/AppDownloadClient.tsx) |
| 5. App 启动与首页 | 打开 App，从首页开始或续办 | `A_app_launch`、`A_home_login_entry_show` / `A_home_login_entry_click`。字典的 HomeViewV2 曝光为 `A_home_preapp_page_view`※ | App 首次打开可与安装归因单独对照。市场安装统计有采用 AppsFlyer install 的报表 |
| 6. App 手机号与验证码 | 登录同一账户，或直接在 App 开户 | `A_login_page_view`、`A_register_phone_input`、`A_register_continue_click`※、`A_otp_input`、`A_otp_verify_success` / `A_otp_verify_fail` | 跨端续办用 UCS 登录记录。确认 Android/iOS 成功登录时补 `success_flag=1`，再用 `user_no` 连回 H5 注册账户 [App 登录页面](../master/h5-loan/src/pages/login/index.tsx) · [UCS 登录服务](../master/jet-ucs/ucs-app/src/main/java/com/jetcredit/finance/ucs/domain/login/service/LoginService.java) |

H5 入口的几个事件系列可以对应不同版本。归因报表中的 App 安装、H5 下载按钮点击和 App 登录分别用各自来源。若复算 H5 下载视图的 App 登录人数，11 月 26 日核验的视图按登录日志的 `client_type IN ('Android','iOS')` 连接，连接条件中未附加 `success_flag=1`。若要分析“真正完成登录”，应显式要求成功状态。 [前端埋点字典](../master/sqlbot/docs/raw/04-database/ai-question-event-fields.md) · [H5 下载漏斗视图文档](../master/jet-data-knowledge/docs/wiki/domains/marketing/tables/dw_product_ads_product_h5_funnel_conversion_view.md) · [广告归因口径](../master/jet-data-knowledge/docs/wiki/domains/marketing/glossary/漏斗归因与转化.md)

## 2. 从填资料到确认授信额度

AP 阶段收集个人、工作、家庭、身份和收款账户信息，让系统能判断是否授信、授信多少。单页的编号会随版本变化。下表按业务目的排列，确认信息页可能随身份识别路径变化，部分用户也会在授信后补做 IBAN。 [JetCredit 主流程](../master/jet-data-knowledge/docs/wiki/domains/credit/glossary/JetCredit主流程.md) · [IBAN 验证与流程完成](../master/jet-data-knowledge/docs/wiki/domains/credit/ambiguity/IBAN验证成功与流程完成.md)

| 顺序与页面 | 用户在做什么 | 对应前端事件 | 系统与业务判定 |
| --- | --- | --- | --- |
| 7. 营销同意页或弹窗 | 选择同意接收哪类营销信息 | H5 `h5_marketing_consent_page_view`※ / `h5_marketing_consent_submit`※。App `A_consent_agree_all`※、`A_consent_agree_state`※ | LPS `/marketing/auth/update` 记录授权。确认实际授权看 `marketing_auth_log` 的授权项和状态 |
| 8. 初始进件或个人信息页 | 看借款金额和月供，填税号、邮箱等资料，点 App 底部 **Continua（继续）** 提交初始进件信息 | H5 `h5_onb_initial_view` / `h5_onb_initial_submit_start`※。App 打开页面自动记录 `A_loan_application_page_view`，继续按钮进入有效提交处理时记录 `A_onboarding_submit_initial` 和 `A_loan_continue_click` | LPS 发起或继续进件，按返回状态跳转。页面提交动作发生在接口返回前。个人信息节点看 `flow_pre.personal_time`。 [按钮配置](../master/h5-loan/src/config/onboardingStageConfig.ts) · [页面提交处理](../master/h5-loan/src/pages/onboarding/index.tsx) |
| 9. 工作信息页 | 填职业、收入等资料 | App `A_employment_info_page_view` / `A_onboarding_submit_work_info`。H5 字典有通用表单 `h5_onb_form_view` / `h5_onb_form_submit_start`※ | LPS / UCS 写入资料，进件节点看 `work_time`。H5 表单对应的业务节点须结合页面版本 |
| 10. 家庭信息页 | 填家庭相关资料 | App `A_family_info_page_view` / `A_onboarding_submit_family_info`。H5 的独立家庭页事件待核 | LPS / UCS 写入资料，进件节点看 `family_time` |
| 11. 身份验证入口 | 进入身份核验并开始扫描 | App `A_identification_info_page_view`、字典的 `A_onfido_start_verification`※。H5 字典的 `h5_onboarding_step3_submit`※ | LPS 发起 KYC，处理厂商响应。排查一次尝试优先找申请号和 `workflow_run_id` |
| 12. 证件正面、背面、人脸采集 | 按指引拍证件、做人脸验证 | App `A_onfido_doc_front_start` / `A_onfido_doc_front_end`、`A_onfido_doc_back_start` / `A_onfido_doc_back_end`、`A_onfido_face_capture_start` / `A_onfido_face_capture_end`。H5 字典的 `h5_onfido_user_analytics`※ / `h5_onfido_sdk_error`※ | Onfido SDK 执行采集，LPS 接收结果。可用这些事件看卡在证件还是人脸。厂商及接入方式按版本确认 |
| 13. 确认身份信息 | 查看识别出来的资料，检查后提交 | App `A_confirm_info_page_view` / `A_onboarding_submit_confirm_info`。报告结束 `A_onfido_report_output_end`。H5 字典的 `h5_onboarding_step3_confirm_submit`※、`h5_onb_verify_identity_ok`※ | 综合 KYC 事实通常查 `user_kyc` 的 `COMPLETED`、`SUCCESS`、`confirmed='Y'`，按报表限定相应场景 |
| 14. IBAN 银行账户页 | 填号、选择银行，提交供校验 | App `A_iban_info_page_view` / `A_onboarding_submit_save_iban`。H5 字典的 `h5_onboarding_step4_iban_page_view`※ / `h5_onboarding_step4_iban_submit`※，字典记录路由 `/onboarding/iban` | LPS `/onboarding/saveIban` 等入口处理。进件节点看 `flow_pre.iban_time`，银行验证通过看 `dwd_lps_user_iban.status='PASS'` 等相应事实 |
| 15. 等待审批、结果页 | 等资料进入审批，查看额度或审批结果 | 字典的 `A_application_waiting_add_iban`※ 是补填 IBAN 提示。成功页继续 `A_onboarding_submit_success`。授信等待页、拒绝页各自的曝光事件待核 | LPS 编排 AP 资料，APV 推进风控。授信完件看 `flow_credit` 已有记录，授信通过看 `credit_status='A'` |
| 16. 额度确认或提额页 | 看获批额度，适用时选择并确认 | `A_upgrade_page_exposure`、`A_upgrade_card_click`、`A_upgrade_continue_click`、`A_upgrade_final_confirm` | LPS `/onboarding/creditConfirm`。额度确认和后续借款申请各有自己的节点 |

**“完件”要先看报表。** 通用授信漏斗以 `flow_credit` 有记录判定完件。2026-11-26 在 Doris 核验的 H5 下载视图中，`credit_finish_rate_pct` 的实际分子是 `iban_pass_uv`，分母是 `reg_uv`，`credit_finish_uv` 仍单列授信进件完成人数。旧 Wiki 留有 7 月的历史核验结论，分析当前视图时按线上定义。 [通用指标口径](../master/jet-data-knowledge/docs/wiki/domains/credit/metrics/指标口径红线.md) · [H5 下载视图文档](../master/jet-data-knowledge/docs/wiki/domains/marketing/tables/dw_product_ads_product_h5_funnel_conversion_view.md)

App 进件的个人、工作、家庭、证件、身份确认、IBAN 是 `/pages/onboarding/index` 里随阶段切换的页面内容，分别触发第 8–14 节点的曝光事件；授信等待和额度结果在 App 路由中有独立页。浏览器还有 `/onboarding/[stage]` 及预申请流程。Lark 有授信阶段增加 OB 补件的方案，遇到该路径时先确认适用的发布版本和人群。 [App 进件阶段](../master/h5-loan/src/pages/onboarding/index.tsx) · [App 路由](../master/h5-loan/src/config/constants/router.ts) · [浏览器进件](../master/h5-loan-next/app/onboarding/[stage]/page.tsx) · [授信 OB 补件技术文档](https://euro-digitech.jp.larksuite.com/wiki/ApMGw6ZCri4thBkjw8oj7UMxpFc)

## 3. 从选择借款金额到到账和还款

LR 阶段处理的是**一笔具体借款**。用户在额度范围内选金额和期数，按规则核验收入，审批后看合同并签署。部分用户无需收入认证，有些路径会补做 IBAN 或身份校验。

| 顺序与页面 | 用户在做什么 | 对应前端事件 | 系统与业务判定 |
| --- | --- | --- | --- |
| 17. 动支首页、方案和分期 | 选金额、分期方案，发起一笔借款 | `A_drawdown_page_view`、`A_drawdown_amount_change`、`A_installment_option_select`、`A_drawdown_submit_start` / `A_drawdown_submit` | LPS `/drawdown/startDrawdown` 创建申请。认定发起动支用 `dwd_lps_flow_pre` 的 `flow_type='LR'` 与 `start_draw_time`。代码里的 `DRAWDOWN_START` 是后端向 MOS 上报的事件 [动支页面](../master/h5-loan/src/pages/drawdown/index.tsx) |
| 18. 补充身份或银行信息 | 流程要求时，重新做人脸识别或改银行账号 | `A_drawdown_face_auth_start`、`A_drawdown_submit_verify_identity`、`A_drawdown_iban_change_click` | LPS 的动支接口和核验事实。换账号点击用于定位页面行为，校验状态要查本次申请的资料 |
| 19. 收入方式选择 | 按页面给的选项选银行授权或上传收入材料 | `A_income_type_page_view`、`A_income_type_tab_switch`、`A_income_type_select_open_banking` / `A_income_type_select_income_proof` | LPS 按规则给可用路径，可能只有一种、两种都有或跳过。实际尝试需回关联相应事实表 |
| 20. Open Banking 引导与银行授权 | 选银行，在银行界面授权读取账户数据，然后回到业务流程 | 引导 `A_income_type_ob_guide_page_view`、`A_income_type_ob_entry_click`，选银行 `A_income_ob_bank_list_view` / `A_income_ob_bank_click`。授权 `A_income_type_open_banking_start` / `A_income_type_open_banking_success`，失败页 `A_income_ob_fail_view` | LPS `/openbanking/start`、厂商回调和结果查询。OB 授权成功看 `lps_ob_main.flow_result='SUCCESS'`，整笔收入核验结果另查 `flow_income_verify` [选银行页面](../master/h5-loan/src/pages/incomeObBankSelect/index.tsx) |
| 21. 收入证明上传与反馈 | 选择工资单等收入文件，上传并等待审核。需要人工协助时，运营可在 BMS 动支详情代客上传 | 入口 `A_income_type_proof_file_click`，提交 `A_income_proof_submit`，完成反馈 `A_income_type_verify_completed_show` / `A_income_type_verify_completed_confirm`。另有人工审核结果相关事件 `A_income_manual_result_view` / `A_income_manual_fail_view` | 客户端行为看 App 事件。BMS 代传由后台消息交给 LPS。实际上传看 `lps_user_income`，审核及整笔收入结果查 `flow_income_verify` 等对应事实 [App 上传组件](../master/h5-loan/src/pages/income/components/IncomeUploadStep.tsx) |
| 22. 提交放款、审批处理中 | 提交本次借款资料，等待本笔核验与审批 | 源码中的 `A_processing_page_close_click`※ 记录关闭处理中页面。近期另见收入处理中页面 `A_income_process_page_view` / `A_income_process_page_close`。放款审批等待页的曝光与提交时机待核 | LPS / APV 处理本笔申请。看提交放款时间用 `view_lps_flow_drawdown.loan_apply_time`，审批可按本笔 LR 查 LPS / APV 的状态 [动支处理中页](../master/h5-loan/src/pages/drawdown/process/index.tsx) |
| 23. 文件与电子签名页 | 看信贷预披露文件 SECCI、合同和还款计划，进入签署 | `A_secci_precontractual_view`※、`A_contract_list_expand`※、`A_repayment_plan_view`、`A_e_sign_page_close_click`※ | LPS 对接合同流程及资方，AGS 支持协议模板、生成及记录。这里的还款计划可以是签前预览 |
| 24. 合同 OTP 验证页 | 接收并输入签约验证码，完成电子签署 | `A_contract_sign_otp_sent`、`A_contract_sign_otp_received`、`A_contract_sign_otp_submitted`、`A_contract_sign_otp_verified`，结果读 `verify_result` | LPS / 资方签约接口处理这笔合同。签约事实看 `flow_drawdown.contact_sign_time`，字段中的 `contact` 是源表拼写 [合同验证码页面](../master/h5-loan/src/pages/drawdown/otp/index.tsx) |
| 25. 放款结果页 | 看处理中、成功或失败结果 | App 有 `/pages/drawdown/accomplish/index`。页面客服点击有埋点，独立到账事件仍待核 | LPS / LCS / 资方链路处理放款。核对 `drawdown_result='02'`、`loan_actual_time`。正式到账金额以有效记录的 `loan_amount` 为准 [结果页面](../master/h5-loan/src/pages/drawdown/accomplish/index.tsx) |
| 26. 借据详情与贷后还款 | 看每期应还、到期日、已还或逾期状态 | App 有 `/pages/repayment/index`、`/pages/repaymentPlan/index` 和借款记录页。还款按钮和支付结果事件仍待核。`A_repayment_plan_view` 已有签前查看含义，按贷后使用前需核对触发位置 | LPS 首页详情可查询还款详情。还款计划回 LCS 的 `jet_lcs_ln_repayment_plan`，支付或核销结果需再对相应贷后业务记录 [还款列表](../master/h5-loan/src/pages/repayment/index.tsx) · [还款计划页面](../master/h5-loan/src/pages/repaymentPlan/index.tsx) · [贷款核心](../master/jet-lcs/docs/wiki/sources/Arch-Project-Overview.md) |

查 OB 和上传时，用 `user_no` 加本笔 LR 的 `pre_req_no = collect_req_no` 关联对应事实。同一笔可以先尝试网银再上传材料，核对每条路径的尝试时要保留两边记录。实际业务口径看下面几页。 [动支与提交放款](../master/jet-data-knowledge/docs/wiki/domains/credit/ambiguity/发起动支与提交放款.md) · [收入认证与 OB 源表](../master/jet-data-knowledge/docs/wiki/domains/openbanking/tables/收入认证与OB源表.md) · [签约](../master/jet-data-knowledge/docs/wiki/domains/drawdown/metrics/签约金额.md) · [放款成功](../master/jet-data-knowledge/docs/wiki/domains/drawdown/metrics/放款成功金额.md) · [还款计划](../master/jet-data-knowledge/docs/wiki/domains/credit/tables/ods_loancore_jet_lcs_ln_repayment_plan.md)

## 4. 公司里的系统分别管什么

![JetCredit 系统分工图](系统分工图.png)

| 系统 | 日常用它回答的问题 | 证据入口 |
| --- | --- | --- |
| **UCS** · 用户与账户 | 这个手机号对应哪个账户？用户是否注册、登录，注册来自哪一端？进件分到了哪个流程版本？ [登录服务](../master/jet-ucs/ucs-app/src/main/java/com/jetcredit/finance/ucs/domain/login/service/LoginService.java) · [分流接口](../master/jet-ucs/ucs-app/src/main/java/com/jetcredit/finance/ucs/interfaces/controller/OnbFlowCtrl.java) | |
| **LPS** · 贷款申请流程 | 这份进件还缺什么？哪次 KYC 或 IBAN 已完成？这笔 LR 走到核验、签约还是放款？ [进件接口](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/onboarding/OnboardingController.java) · [动支接口](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/drawdown/DrawdownController.java) | |
| **APV** · 风控审批 | 授信或动支风控工作流走到哪一步？审批决策是什么？ [APV 项目说明](../master/jet-apv/README.md) | |
| **AMS** · 授信额度 | 查授信额度及额度相关操作。APV 管审批过程，AMS 提供额度查询及管理接口 [AMS 额度接口](../master/jet-ams/ams-api/src/main/java/com/jetcredit/finance/ams/facade/ICreditLimitFacade.java) | |
| **jet-cdp / ECS** · 资信与外部服务 | `jet-cdp` 是 Credit Data Platform，接入 CRIF、CTC、Experian 等资信数据。ECS 提供外部服务连接，例如 Onfido [资信平台](../master/jet-cdp/README.md) · [Onfido 接口](../master/jet-ecs/ecs-api/src/main/java/com/jetcredit/finance/ecs/interfaces/facade/OnfidoFacade.java) | |
| **AGS** · 协议文档 | 这一环节展示或生成哪个版本的协议，保存了什么文件或协议记录？ [协议模板接口文档](../master/jet-ags/Agreement_Template_API_Doc.md) · [LPS 合同服务](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/domain/loan/service/ContractService.java) | |
| **LCS / LoanCore** · 贷款核心 | 有没有形成借据？每期什么时候到期、应还多少？应用侧的放款结果如何与核心对账？ [贷款核心调用](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/domain/loan/service/LoanService.java) · [LCS 还款计划](../master/jet-data-knowledge/docs/wiki/domains/credit/tables/ods_loancore_jet_lcs_ln_repayment_plan.md) | |
| **Compass、Onfido 与 OB 厂商** · 外部参与方 | 资方接口返回什么？证件与人脸结果如何？网银授权和账户数据获取是否成功？ [合同 OTP 排查](../master/jet-data-knowledge/docs/wiki/domains/drawdown/glossary/合同签约问题排查.md) · [KYC 回调](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/bclient/KycCallbackController.java) · [OB 接口](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/openbanking/OpenBankingController.java) | |
| **BMS** · 内部业务管理后台 | 运营在哪里查记录、改业务配置、人工协助用户？已有资料可核对导流管理、动支详情代传收入证明、贷中批量调额、营销回传记录 [导流后台功能](../master/jet-lps/docs/raw/02-architecture/raw-design-lead-bms.md) · [LPS 代传处理](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/domain/income/service/IncomeProofUploadService.java) · [APV 调额接口](../master/jet-apv/apv-api/src/main/java/com/jetcredit/finance/apv/modules/bms/facade/BmsQueryFacade.java) · [MOS 回传接口](../master/jet-mos/mos-api/src/main/java/com/jetcredit/finance/mos/ops/facade/MosEventReportOpsDubboFacade.java) | |
| **CRM** · 客户运营 | 查用户召回、活动参与、客户旅程、外呼、用户问题与收入审核等功能。实际可见菜单随权限配置 [LPS 调用 CRM 活动参与](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/MarketingAuthController.java) · [CRM 外呼记录](../master/jet-data-knowledge/docs/wiki/domains/collection/tables/dw_ops_view_crm_outbound_call_record.md) · [CRM 项目说明](../master/jet-crm/README.md) | |
| **LBL（运营圈人 / MA）** · 标签、客群与策略 | 按什么标签圈出未完件或未动支用户？策略画布选择哪些人触达？ [LBL 项目说明](../master/jet-lbl/README.md) · [客群与触达](../master/jet-data-knowledge/docs/wiki/domains/marketing/glossary/CDP客群名单运算与触达口径.md) | |
| **IMS** · 消息发送 | 验证码或通知有没有发送，走哪个通道，发送和回执的结果是什么？ [IMS 项目说明](../master/jet-ims/README.md) · [UCS 调用实例](../master/jet-ucs/ucs-app/src/main/java/com/jetcredit/finance/ucs/domain/login/service/LoginService.java) | |
| **MAS / MOS / DMP** · 广告链路 | MAS 管素材和投放工作台。MOS 做媒体归因及转化回传。DMP 管广告侧人群包和上传等营销数据 [MAS 投放工作台](../master/jet-mas/mas-web/README.md) · [MOS 归因回传](../master/jet-data-knowledge/docs/wiki/domains/marketing/glossary/漏斗归因与转化.md) · [DMP 人群上传](../master/jet-data-knowledge/docs/wiki/domains/marketing/glossary/DMP人群上传批次与人数口径.md) | |
| **分析采集 / Doris / 观远** · 数据分析 | 采集记录用户动作，Doris 汇合埋点与业务状态，观远展示指标和看板。真正需要对账时，先确认各字段和报表定义 [主流程与数仓分层](../master/jet-data-knowledge/docs/wiki/domains/credit/glossary/JetCredit主流程.md) · [埋点字典](../master/sqlbot/docs/raw/04-database/ai-question-event-fields.md) | |

把 CRM 放进一个例子。假设有一组已注册、还没把资料交齐的用户。运营可以先按标签和规则圈选用户，再用短信链接或外呼召回。打开活动链接后，LPS 有调用 CRM 登记参与的入口。用户回到 H5 或 App 后，页面曝光和点击看埋点，是否完成申请看 LPS 的 `flow_credit`，如需看签约或到账再沿 LR 查。这个例子说明了 **选谁、有没有触达、有没有回到页面、有没有办成** 分别需要哪些记录。一个实际活动走哪些通道，还要结合该活动配置核对。 [活动参与口径](../master/jet-data-knowledge/docs/wiki/domains/marketing/glossary/漏斗归因与转化.md) · [CRM 外呼记录](../master/jet-data-knowledge/docs/wiki/domains/collection/tables/dw_ops_view_crm_outbound_call_record.md)

### BMS 在哪些时候介入

| 运营要做什么 | 在 BMS 上怎么做 | 业务处理在哪里 |
| --- | --- | --- |
| 协助客户补交收入证明 | 在动支详情代该笔 LR 上传。在同页收入证明记录中查看 OCR 和认证结果，`authResult='OK'` 渲染为绿色 | BMS 发事件给 LPS。LPS 重查申请状态和上传条件，通过后启动识别与核验并记录结果。复盘时按 LR 对齐后台上传记录和核验结果 [BMS 动支详情](../master/jet-bms/front_vue/src/views/Customer/DrawdownDetail.vue) |
| 给一批用户调额 | 在贷中管理上传名单、审批批次，再查调额结果 | APV 接收批次、执行校验和后续调额处理。查核心处理成功可看正式记录状态 `LCS_SUCC` |
| 配置合作机构导流 | 在导流管理维护机构、策略和版本，查匹配记录 | LPS 处理配置写入与面向客户的导流匹配 |
| 排查广告转化回传 | 在「营销管理 → 回传记录」查询或发起补传 | MOS 查询回传记录并执行补传。媒体是否接收看回传结果 |

外呼进展看 CRM，代传操作与结果展示看 BMS，核验处理和原始记录看 LPS。BMS 用借款申请号拉取 LPS 的收入证明记录，页面展示 OCR 内容、认证结果、认证时间和错误码。判断整笔收入认证是否通过，仍以整笔收入核验事实为准；运营查看的单次材料结果用于定位具体尝试。 [BMS 页面](../master/jet-bms/front_vue/src/views/Customer/DrawdownDetail.vue) · [BMS 查询与提交实现](../master/jet-bms/bms-web/src/main/java/com/jetcredit/finance/bmsweb/service/drawdown/impl/DrawdownServiceImpl.java)

**HEIC 实例。** 本地 BMS `e7103b32` 的文件选择器只列 PDF/JPG/JPEG/PNG，生成上传地址的后端接口也校验相同后缀，原始 `.heic` 不在该入口的允许范围。App 内 H5 `fe239026` 的公共分类识别 HEIC/HEIF，收入上传组件接受 `image/*` 和 PDF；这能证明前端选择和分类处理，App 各端实际选取、上传后格式、LPS 解码和 OCR 还需要端到端验收。此前只看到 Lark 关联文档标题提到 HEIC，需求范围及生产放量未复核。 [BMS 格式校验](../master/jet-bms/bms-web/src/main/java/com/jetcredit/finance/bmsweb/service/drawdown/impl/DrawdownServiceImpl.java) · [App 文件类型](../master/h5-loan/src/utils/mediaFileType.ts) · [App 收入上传](../master/h5-loan/src/pages/income/components/IncomeUploadStep.tsx)

## 5. 拿着这张图怎么查一个卡点

1. **先说清楚卡在哪两个动作之间。** 例如“看了下载页，没点下载”查两条 H5 事件。若问“点完下载后有没有回到 App”，分开看 App 打开和 App 成功登录。登录前的 H5 事件通常以 `inner_device_id` 观察，登录后优先使用可信的 `user_no`。跨端设备标识能否对齐，要看来源和关联依据。
2. **先看曝光，再看点击或提交，最后看业务事实。** 例如 App 合同 OTP 流程可以按已发送、已提交、已验证分层。前端 OTP 校验成功时可按 `verify_result='success'` 看，合同签好后要有 `contact_sign_time`，实际放款再看 `loan_actual_time` 与结果。更细的签约定位可用 `loan_req_no`，再按需要对齐合同和供应商调用记录。
3. **分析一笔借款就带申请号，分析一批用户就先定时间轴。** 同一用户可能重复认证或多次借款。申请级拆解找 AP/LR 请求号。经营报表的“今天签了多少”按签约日，“这批注册后来签了多少”按注册日和观察窗口。H5 下载视图则以该视图定义的首曝日和窗口为准。

**查页面动作有两条采集线。** Firebase Analytics 的事件可由 UserTrace 在 BigQuery 按 `pvId` 浏览。页面事件标记 `sendLps: true` 时还会走业务埋点上报。比如浏览器登录页里的 `h5_phone_input_submit` 在该源码调用没有设置 `sendLps`，`h5_login_page_view` 有设置。这有助于解释为什么一个事件在源码里存在，Doris 可能查不到。 [UserTrace](../master/user-trace/README.md) · [浏览器登录埋点](../master/h5-loan-next/app/login/page.tsx)

**查 Doris 落表时沿部署链核对。** `dw_product.jet_lps_lps_report_event` 是已查过的事件表，可看 `report_event_name`、`dt`、`created_time`、`event_timestamp`、`inner_device_id`、`user_no` 和 `params`。LPS 有原有接收实现；TKS 新仓库有同路径 `POST /report/event/add` 的接收实现，向 Kafka 写入并等待确认，外部消费任务再负责进 Doris。生产请求是否切到 TKS、哪个任务负责消费，以及是否落表，都需分别核验。 [原 LPS 接收实现](../master/jet-lps/lps-app/src/main/java/com/jetcredit/finance/lps/interfaces/controller/ReportEventController.java) · [TKS 接入说明](../master/jet-tks/README.md)

### 核验范围

- 2026-11-26 查验 Doris 的事件表结构与 H5 下载漏斗视图定义。抽查事件使用 2026-11-19 至 2026-11-25 的 `dt` 分区，只观察事件名称是否出现，不读取用户明细或事件参数。表中共核验 109 个 H5 / App 事件，检出 84 个，25 个未检出。
- `h5_onb_initial_view`、`h5_onb_form_view` 和 `A_income_type_open_banking_success` 的最新分区为 11-19。事件落库只确认该表存在记录，页面触发位置、全量覆盖和其他采集通道要分别核对。
- 2026-12-03 核对本地 HEAD：`h5-loan-next 04e38b8`、`h5-loan fe239026`、`app c7cdaac`、`ios-loan 3229589`、`jet-bms e7103b32`、`jet-crm ced3b211`、`jet-cdp 185e2976`、`jet-lps 676a8b80`、`jet-ucs fb8afbd`、`jet-apv 3494679d`、`jet-lcs 7346bef`、`jet-tks 13e5515`、`user-trace 14e131f`。提交与线上版本待发布证据对齐。此次复核使用本地源码与此前已读的 Lark 材料，未重查生产埋点或 UI。

## 6. 组织、岗位与学习顺序

能确认的是之前在 Lark 通讯录可见 **Technical Support Department**，以及需求流程说明里的**业务方、技术方**协作流程。需求池的「C 端产品」「市场&营销」「风险」「运营+客服」是学习入口；正式部门名称、负责人、岗位汇报线还需要组织资料。下面用可验证的职责说明一件事由哪些角色交接。 [需求流程说明](https://euro-digitech.jp.larksuite.com/wiki/WAfswVQzpi66cfkSRrnjbTC1pVv) · [需求池](https://euro-digitech.jp.larksuite.com/wiki/IErgw35g2inJLfkhIATjvdIOpvb?table=tbl3c6k82DqdVfQr&view=vewL6TrEga)

| 想弄清什么 | 涉及的工作角色 | 先看什么 |
| --- | --- | --- |
| 运营为什么要代传、哪些入口应该兼容 | 运营、产品、相关业务方 | 需求池、适用入口和验收标准 |
| 用户或运营在哪个页面点了什么 | H5 / App 或管理后台前端 | 浏览器 H5、App WebView、BMS 页面及埋点 |
| 到底是谁收到请求、如何推进申请 | 后端、相关资信或风控研发 | LPS、UCS、APV、CDP、AMS、LCS 等对应接口和结果 |
| 测起来是否通过、是否发到运营使用的环境 | 测试、研发与发布流程参与人 | 自动化测试仓库、验收用例、版本发布记录 |
| 上线后有多少失败、失败率怎么变 | 数据研发与分析 | TKS 或 UserTrace 的采集证据，Doris 业务表和观远报表口径 |

每次约 8–12 分钟，从一个真实页面和按钮讲起。先说客户做了什么、为什么要做、点完会发生什么，再把埋点放在对应操作旁备查。小测考的是能否用业务语言解释这个操作。 [学习路线与本次小课](../JetCredit学习计划/lesson01.html)

## 7. 仓库索引

以下为本次学习可用的 49 个来源按用途建立的索引。表中是定位资料的入口；前文链接对应已抽查的核心实现。新一代审批和决策有自己的方案，需结合实际调用和部署确认启用范围。

| 想看哪类问题 | 仓库 |
| --- | --- |
| 浏览器 H5、App 内页和原生容器 | `h5-loan-next`、`h5-loan`、`app`、`ios-loan` |
| 账户、申请、审批、协议、额度、贷款核心与网关 | `jet-ucs`、`jet-lps`、`jet-apv`、`jet-ags`、`jet-ams`、`jet-lcs`、`jet-gateway`、`jet-bgw` |
| 资信、第三方连接、特征、规则、模型和决策 | `jet-cdp`、`jet-ecs`、`jet-rfp`、`jet-rep`、`jet-mep`、`jet-grp`、`jet-dsion`、`jet-apv-it` |
| 运营、营销、人群、短链与消息 | `jet-bms`、`jet-crm`、`jet-lbl`、`jet-ims`、`jet-mas`、`jet-mos`、`jet-dmp`、`jet-sls` |
| 埋点、轨迹、日志、告警、数仓 SQL 和 AI 平台 | `jet-tks`、`user-trace`、`jet-log`、`jet-gas`、`sqlbot`、`jet-ai` |
| 自动化与专项测试 | `euro-qa`、`test-case` |
| 公共框架、测试环境部署和静态素材 | `jet-msf`、`jetcredit-stg5-helm`、`pubproxy`、`s3-deploy-cli`、`loan-static-file`、`loan-static-file2`、`loan-static-file-documents`、`loan-static-file-video` |
| 文件共享、示例或职责待进一步确认 | `file-sharing`、`demo`、`msf-test-demo`、`private_project_demo`、`jet-cps` |

审批架构可以从 APV 常规链路与新一代 ITA 决策方案两边入手；后者文档把审批业务与特征、规则、模型编排拆开描述。验证一个页面用测试用例和版本；看某个用户的动作顺序用轨迹；统计一批用户则落回定义明确的数仓口径。 [ITA 审批方案](../master/jet-apv-it/README.md) · [决策平台](../master/jet-dsion/README.md) · [自动化测试](../master/euro-qa/auto_test_euro/README.md) · [来源清单](../repo-sync/scope.json)
