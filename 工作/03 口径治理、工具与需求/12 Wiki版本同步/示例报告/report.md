# SQLbot 首次影响核对报告

实际执行：2026-12-03T04:25:34+01:00 → 2026-12-03T04:36:00+01:00（Europe/Rome）。
触发：用户要求立即执行sqlbot首次影响核对，更新已有Wiki、校验推送，并在指定Lark群发送两个报告链接。

## 本轮范围与拉取

- 本轮只重新拉取sqlbot与知识库两个独立仓库；未重复拉取其他50库，不能将此前全量拉取计入本轮。
- 两库当前master、有上游、工作区干净且无未推送提交，执行git pull --ff-only --no-rebase均成功。
- 维护范围为scope.json的49个来源；知识库自身只同步，不作为来源触发重复整理。隔周三Europe/Rome当地10:00安排保持不变。

| 仓库 | 分支 | 拉取前 SHA | 拉取后 SHA | 结果 |
| --- | --- | --- | --- | --- |
| master/sqlbot | master | c0780d782cfdbaccd1ddfac483d8b624899e09e4 | c0780d782cfdbaccd1ddfac483d8b624899e09e4 | success |
| master/jet-data-knowledge | master | fa66f6ee10bd97de139fbc324f72e7871d35d4e0 | fa66f6ee10bd97de139fbc324f72e7871d35d4e0 | success |

## 源版本与基线

- 初始Wiki消费基线为空：此前sqlbot仅拉取，尚未完成首次Wiki核对；不能把本次零新增提交解释为零待办。
- 历史登记比较点：`39fcc461aff8a639e7a5976f81090312463bbc8c`（2026-11-16登记，只用于帮助定位历史未消费变化）。
- 本轮源码：`c0780d782cfdbaccd1ddfac483d8b624899e09e4`；提交时间2026-12-01T11:18:59+01:00（Europe/Rome）；远程tags查询成功但无refs。
- **实际打版/上线日期未核实**，未取得发布流水线或生产执行证据。各修改页均有完整SHA、文件链接、核对日期和证据范围。
- 初次按当前快照与已有主题核对；历史比较点到HEAD有19个变化文件，另读2个支撑文件。未变化SQL做主题及表引用定位，不声称每条SQL与Wiki完全一致。

## 19个变化文件的核对与承载

| 源文件 | 核对判定与已有Wiki |
| --- | --- |
| [dashboard/marketing/audience/user_label/20_label_segment1_ab_bkup.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/audience/user_label/20_label_segment1_ab_bkup.sql) | DMP 人群上传批次与人数口径：补充差异化人群标签命中条件与只写1、不自动清除旧命中的行为，避免当作实时筛选人数。 |
| [dashboard/marketing/creative/dim_creative_meta_ad_asset.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/creative/dim_creative_meta_ad_asset.sql) | 素材投放状态与图片预检口径：说明单图/单视频结构快照兜底、AD_PROFILE空播放指标、历史标签变化及素材多行去重。 |
| [dashboard/marketing/creative/dm_creative_effect_cohort_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/creative/dm_creative_effect_cohort_daily.sql) | 素材投放状态与图片预检口径：说明单图/单视频结构快照兜底、AD_PROFILE空播放指标、历史标签变化及素材多行去重。 |
| [dashboard/marketing/creative/dm_creative_effect_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/creative/dm_creative_effect_daily.sql) | 素材投放状态与图片预检口径：说明单图/单视频结构快照兜底、AD_PROFILE空播放指标、历史标签变化及素材多行去重。 |
| [dashboard/marketing/creative/dm_creative_event_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/creative/dm_creative_event_daily.sql) | 素材投放状态与图片预检口径：说明单图/单视频结构快照兜底、AD_PROFILE空播放指标、历史标签变化及素材多行去重。 |
| [dashboard/marketing/funnel/cfg_ads_cpa_cost.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/cfg_ads_cpa_cost.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。 |
| [dashboard/marketing/funnel/dm_ads_campaign_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_daily.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。；DWS 与 DM 集市表：补全媒体整点累计快照、同小时幂等、相邻快照差值和成本两步加工依赖。 |
| [dashboard/marketing/funnel/dm_ads_campaign_daily_cpa.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_daily_cpa.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。；DWS 与 DM 集市表：补全媒体整点累计快照、同小时幂等、相邻快照差值和成本两步加工依赖。 |
| [dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。；Cohort 与 T+N 转化：注明主转化随TN和cohort重复，固定窗口/快照后汇总，避免多窗口累加。 |
| [dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily_refresh_ads.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily_refresh_ads.sql) | Cohort 与 T+N 转化：注明主转化随TN和cohort重复，固定窗口/快照后汇总，避免多窗口累加。 |
| [dashboard/marketing/funnel/dm_ads_campaign_effect_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_effect_daily.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。 |
| [dashboard/marketing/funnel/dm_ads_campaign_effect_tn.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/funnel/dm_ads_campaign_effect_tn.sql) | 广告投放指标口径：补全媒体主转化原值单位、NULL语义、下游传递及Tradedoubler多事件计费、含税成本和执行依赖。；Cohort 与 T+N 转化：注明主转化随TN和cohort重复，固定窗口/快照后汇总，避免多窗口累加。 |
| [dashboard/marketing/snapshot/dm_ads_campaign_event_daily.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/snapshot/dm_ads_campaign_event_daily.sql) | dm_ads_campaign_event_daily：补充广告组/广告及新客群维度，注明主转化仅广告行有值和媒体原始价值的单位边界。 |
| [dashboard/marketing/snapshot/dws_market_media_ad_report_hourly.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/marketing/snapshot/dws_market_media_ad_report_hourly.sql) | DWS 与 DM 集市表：补全媒体整点累计快照、同小时幂等、相邻快照差值和成本两步加工依赖。 |
| [dashboard/product/20260811/dwd_lps_web_source_detail.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/product/20260811/dwd_lps_web_source_detail.sql) | 钦定表与近重复表：补全注册前最新来源、设备与用户粒度、空值/OV回退顺序，以及历史明细的使用条件。；DWD 明细表：把最新来源主表与全量历史明细纳入现有DWD说明，统一链接到既有来源路由页。 |
| [dashboard/product/H5点击下载认证完件转化.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/product/H5%E7%82%B9%E5%87%BB%E4%B8%8B%E8%BD%BD%E8%AE%A4%E8%AF%81%E5%AE%8C%E4%BB%B6%E8%BD%AC%E5%8C%96.sql) | dw_product.ads_product_h5_funnel_conversion_view：补充H5脚本新分组表达式，保留历史成品视图证据范围并维持DW字段路由。 |
| [dashboard/product/dwd_lps_web_source.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/product/dwd_lps_web_source.sql) | 钦定表与近重复表：补全注册前最新来源、设备与用户粒度、空值/OV回退顺序，以及历史明细的使用条件。；DWD 明细表：把最新来源主表与全量历史明细纳入现有DWD说明，统一链接到既有来源路由页。；dw_product.ads_product_h5_funnel_conversion_view：补充H5脚本新分组表达式，保留历史成品视图证据范围并维持DW字段路由。 |
| [dashboard/product/dws_product_user_tag_wide.sql](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/dashboard/product/dws_product_user_tag_wide.sql) | dws_product_user_tag_wide：修正分组优先级、最新记录选择和credit_status空字符串；注明仓库2小时发现窗与历史调度说明的差异。 |
| [monitoring/dolphin/alert_core_biz/README.md](https://git.eurodigi.tech/bot/sqlbot/-/blob/c0780d782cfdbaccd1ddfac483d8b624899e09e4/monitoring/dolphin/alert_core_biz/README.md) | 监控播报口径：补充核心业务OTP告警仅统计SMS、按日志笔数及created_time窗口，避免混入其他OTP渠道。 |

## 120份SQL主题与表引用映射

下面的“语义核对”指已阅读变化及当前定义；“主题定位”只表示目录/表引用映射，没有据此制造业务结论。完整150文件清单、表引用及覆盖模式保存在本轮本地初始核对账本。

| SQL文件 | 主题 / 已有承载 | 实际覆盖 |
| --- | --- | --- |
| `dashboard/marketing/audience/user_device_advertising_id/insert_user_advertising_id.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_device_advertising_id/insert_user_advertising_id_v2.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_identifier/dws_mos_audience_user_identifier.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/10_truncate.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_complete_flag.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_email_changed.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_flow_type.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_iban_bank_code.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_jet_appr_result.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_red_flag.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_register_flag.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_register_flag_ex7d.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 主题及表引用定位 |
| `dashboard/marketing/audience/user_label/20_label_segment1_ab_bkup.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 语义核对 |
| `dashboard/marketing/audience/user_label/90_upsert.sql` | 人群标识与标签 / DMP人群上传批次与人数口径 | 语义核对 |
| `dashboard/marketing/conversion/dm_mos_ads_conversion_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/conversion/dm_mos_ads_conversion_source_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/conversion/dm_mos_ads_conversion_source_daily_n.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/creative/dim_creative_meta_ad_asset.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 语义核对 |
| `dashboard/marketing/creative/dm_creative_asset_video_daily.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 主题及表引用定位 |
| `dashboard/marketing/creative/dm_creative_audit_detail.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 主题及表引用定位 |
| `dashboard/marketing/creative/dm_creative_effect_cohort_daily.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 语义核对 |
| `dashboard/marketing/creative/dm_creative_effect_daily.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 语义核对 |
| `dashboard/marketing/creative/dm_creative_event_daily.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 语义核对 |
| `dashboard/marketing/creative/tiktok/dm_tiktok_ad_effect_daily.sql` | 素材映射与效果 / 素材投放状态与图片预检口径 | 主题及表引用定位 |
| `dashboard/marketing/funnel/cfg_ads_cpa_cost.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/cfg_ads_fixed_cost.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/funnel/dim_ads_campaign.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/funnel/dm_ads_campaign_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_ads_campaign_daily_cpa.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_alter_add_funnel_dims.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_cohort_daily_refresh_ads.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_daily_with_tn.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/funnel/dm_ads_campaign_effect_tn.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/funnel/dm_user_growth_wide.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/marketing/snapshot/dm_ads_campaign_event_daily.sql` | 营销归因与队列 / 广告投放指标口径 | 语义核对 |
| `dashboard/marketing/snapshot/dws_market_media_ad_report_hourly.sql` | 媒体小时快照 / DWS与DM集市表 | 语义核对 |
| `dashboard/marketing/snapshot/dws_market_meta_ad_user_day.sql` | 营销归因与队列 / 广告投放指标口径 | 主题及表引用定位 |
| `dashboard/operations/0512-加OB后动支率影响监控.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/0514.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/bi_crm_campaign_participation.sql` | 运营触达与参与 / DWS与DM集市表 | 主题及表引用定位 |
| `dashboard/operations/bi_ivr_agg.sql` | 运营触达与参与 / DWS与DM集市表 | 主题及表引用定位 |
| `dashboard/operations/bi_ivr_log_detail.sql` | 运营触达与参与 / DWS与DM集市表 | 主题及表引用定位 |
| `dashboard/operations/dw_product.drawdown_full_hq.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/dw_product.register_onboarding_full_hq.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_complete_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_credit_amt_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_credit_cnt_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_funnel_hourly_timeseries.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_funnel_hourly_timeseries_wow.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_funnel_hourly_timeseries_yesterday.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_loan_amt_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_loan_cnt_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_login_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/operations/grafana_reg_daily_compare.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `dashboard/product/202605/bi_dws_income_verify_report.sql` | 收入认证 / 收入认证与OB源表 | 主题及表引用定位 |
| `dashboard/product/202605/dwd_income_verify_first_last.sql` | 收入认证 / 收入认证与OB源表 | 主题及表引用定位 |
| `dashboard/product/202605/dws_income_verify_report.sql` | 收入认证 / 收入认证与OB源表 | 主题及表引用定位 |
| `dashboard/product/20260811/dwd_lps_web_source_detail.sql` | 来源选单与明细 / 钦定表与近重复表 | 语义核对 |
| `dashboard/product/20260811/dws_mos_audience_user_identifier.sql` | 产品归因与漏斗 / DWS与DM集市表 | 主题及表引用定位 |
| `dashboard/product/20260811/dws_mos_audience_user_label.sql` | 产品归因与漏斗 / DWS与DM集市表 | 主题及表引用定位 |
| `dashboard/product/H5点击下载认证完件转化.sql` | H5事件与来源 / dw_product_ads_product_h5_funnel_conversion_view | 语义核对 |
| `dashboard/product/daily_income_verify_stats.sql` | 收入认证 / 收入认证与OB源表 | 主题及表引用定位 |
| `dashboard/product/dwd_lps_web_source.sql` | 来源选单与明细 / 钦定表与近重复表 | 语义核对 |
| `dashboard/product/dws_ops_trustpilot_email_review_reach_agg.sql` | 评价触达 / 营销业务术语 | 主题及表引用定位 |
| `dashboard/product/dws_ops_trustpilot_review_reach_stage_loan_wide.sql` | 评价触达 / 营销业务术语 | 主题及表引用定位 |
| `dashboard/product/dws_product_user_tag_wide.sql` | 产品用户标签 / dws_product_user_tag_wide | 语义核对 |
| `monitoring/dolphin/alert_campaign/alert_audience_not_use.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/01_ddl_cfg_alert_rule.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/02_dml_cfg_alert_rule_seed.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/03_ddl_dws_alert_metric_result.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/04a_insert_result_user.sql` | 监控与告警 / 监控播报口径 | 语义核对 |
| `monitoring/dolphin/alert_core_biz/04b_insert_result_credit.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/04c_insert_result_draw.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/alert_core_biz/05_query_alert_lark_msg.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_bak/dws_behavior_alert_broadcast_msg.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_bak/dws_behavior_alert_metrics_hourly_ddl.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_bak/dws_behavior_alert_metrics_hourly_insert.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_campaign/dws_funnel_metrics_campaign_hourly_ddl.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_campaign/dws_funnel_metrics_campaign_hourly_insert.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_campaign/dws_funnel_metrics_campaign_hourly_migration_media_code.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_campaign/fs/count_fs.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_campaign/fs/query_fs.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_daily_realtime/dws_funnel_metrics_daily_realtime_hourly_ddl.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_daily_realtime/dws_funnel_metrics_daily_realtime_hourly_insert.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_daily_realtime/dws_funnel_metrics_daily_realtime_hourly_query.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_media/dws_funnel_metrics_media_hourly_ddl.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_media/dws_funnel_metrics_media_hourly_insert.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_media/dws_funnel_metrics_media_hourly_query.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_risk/dws_risk_onboarding_quality_hourly_alter_add_segment1.sql` | 风控进件监控 / dws_risk_onboarding_quality_hourly | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_risk/dws_risk_onboarding_quality_hourly_ddl.sql` | 风控进件监控 / dws_risk_onboarding_quality_hourly | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_risk/dws_risk_onboarding_quality_hourly_insert.sql` | 风控进件监控 / dws_risk_onboarding_quality_hourly | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_risk/risk_onboarding_quality_hourly_channel_query.sql` | 风控进件监控 / dws_risk_onboarding_quality_hourly | 主题及表引用定位 |
| `monitoring/dolphin/broadcast_risk/risk_onboarding_quality_hourly_query.sql` | 风控进件监控 / dws_risk_onboarding_quality_hourly | 主题及表引用定位 |
| `monitoring/dolphin/（废弃）broadcast_device/dws_funnel_broadcast_query.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/（废弃）broadcast_device/dws_funnel_metrics_hourly_ddl.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/dolphin/（废弃）broadcast_device/dws_funnel_metrics_hourly_insert.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_ad_spend_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_ad_spend_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_complete_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_complete_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_credit_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_credit_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_install_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_install_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_register_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_register_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_sign_slice_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_sign_slice_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_sign_t0_dod.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `monitoring/grafana-废弃迁移到dolphin/alert_behavior_sign_t0_wow.sql` | 监控与告警 / 监控播报口径 | 主题及表引用定位 |
| `workflow/ddl/dw_product.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/ddl/dwd.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/ddl/dwd_user_apply_wide.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/dml/dwd_product_funnel.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/dml/flow_pre.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/dml/iban.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |
| `workflow/dml/income.sql` | 收入认证 / 收入认证与OB源表 | 主题及表引用定位 |
| `workflow/dml/kyc.sql` | 产品事实与运营漏斗 / JetCredit主流程 | 主题及表引用定位 |

## Wiki与评测修改

- 直接更新11个已有主题页面及1个Wiki日志，无新增Wiki页面。补充语义注册表的来源/币种说明，未改变9个既有指标SQL模板。
- 新增6条行为回归：注册前来源、媒体价值与窗口、CPA多事件计数、标签旧命中保留、素材快照去重、SMS告警范围。既有16条SQL探针文本未改。

- `config/semantic_registry.yml`
- `docs/wiki/domains/credit/tables/dws_product_user_tag_wide.md`
- `docs/wiki/domains/marketing/glossary/Cohort与TN转化.md`
- `docs/wiki/domains/marketing/glossary/DMP人群上传批次与人数口径.md`
- `docs/wiki/domains/marketing/glossary/监控播报口径.md`
- `docs/wiki/domains/marketing/glossary/素材投放状态与图片预检口径.md`
- `docs/wiki/domains/marketing/metrics/广告投放指标口径.md`
- `docs/wiki/domains/marketing/tables/dm_ads_campaign_event_daily.md`
- `docs/wiki/domains/marketing/tables/dw_product_ads_product_h5_funnel_conversion_view.md`
- `docs/wiki/log.md`
- `docs/wiki/shared/tables/DWD明细表.md`
- `docs/wiki/shared/tables/DWS与DM集市表.md`
- `docs/wiki/shared/tables/钦定表与近重复表.md`
- `evals/behavior_rubrics.json`
- `evals/cases.json`
- `evals/probe_sql.json`

## 质量门禁与提交验证

- 使用Git Bash执行bash scripts/check_all.sh：111页、45 cases、25 behavior rubrics、16条既有SQL模式检查、9语义指标均通过；无重复标题或悬空双链。
- 新增6条行为规则各通过正例与禁止输出匹配检查；这些是规则自测，不能作为实际Agent自然语言端到端评测。
- 28个固定源码引用、21个唯一文件以git cat-file -e校验存在；git diff --check、敏感信息及绝对本机链接扫描通过。
- 本轮新在线SQL执行数为0；门禁读取的历史在线结果/fixture来自2026-11-30，不冒充本次实时跑数。
- 仅显式暂存16个知识库文件，作者与提交者均为jamie.zhao@euro-digitech.com；无源SQL修改或推送。
- Wiki提交：[d33df11ced37b2bfaf1caec39f4a0c9c605dd100](https://git.eurodigi.tech/ai/jet-data-knowledge/-/commit/d33df11ced37b2bfaf1caec39f4a0c9c605dd100)；普通push成功，独立ls-remote返回同一完整SHA。
- sqlbot保持本轮源码HEAD与干净工作区；知识库HEAD为本轮提交且干净。首次基线仅在以上远端验证后推进。
- 报告与Wiki分开提交；随后独立核验两份报告发布，按Wiki SHA去重发送到test-petertest-alert联络点。实际发布与投递结果另存published-links及delivery-validation记录，不以本段预先宣称已通知。

## 未验证项与证据缺口

- 首次核对范围：150个跟踪文件的主题定位、120份SQL的主题/表引用映射；对登记基线之后19个变化文件及2个支撑文件核对当前语义。其余未改文件仅做定位，不宣称全量SQL逐语句审计或全库与生产一致。
- 未执行源SQL、DDL补列、视图重建、历史回填、调度或告警。未执行新在线SQL、schema或结果对账；门禁中的既有结果与fixture来自2026-11-30历史记录。
- 远程tag查询成功但无refs，未取得发布流水线；实际打版、上线、生产表结构、会话时区、任务顺序与运行频率未核实。源码时间已换算为Europe/Rome，不能用提交时间代替打版日期。
- CPA源码缺少注册时间显式下界及事件del_flag过滤，异常数据影响待核实；主转化价值保留媒体原值，合同、币种/单位、配置生效及事件映射不能凭文件确认。
- GitLab报告继承知识库权限；Webhook code=0仅证明API受理，不证明成员已读或所有成员有访问权限。
