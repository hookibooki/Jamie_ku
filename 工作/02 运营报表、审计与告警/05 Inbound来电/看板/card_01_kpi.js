// KPI 区：6 张单值卡，基于周汇总行（stat_day=ALL 且 stat_zone=ALL）口径，全期累计
// 比率类 KPI 一律用分子/分母 calcField 现算，维度变化不失真

var kpiWeekRows = [
    filterField(DS, "stat_day", FilterType.EQ, ["ALL"]),
    filterField(DS, "stat_zone", FilterType.EQ, ["ALL"])
];

var c1 = createCard(ChartType.SINGLE_VALUE, "来电通数（累计）")
    .setId("s76c077df38b27ef7a5cd618")
    .bindDataset(DS)
    .setDescription("Inbound 呼入来电总量（累计），口径：sum(call_num)，取周汇总行（stat_day=ALL, stat_zone=ALL）。")
    .addMetric(f("call_num", { aggrType: AggrType.SUM, alias: "来电通数" }));
kpiWeekRows.forEach(function (flt) { c1.addFilter(flt); });
registerCard(c1.build());

var c2 = createCard(ChartType.SINGLE_VALUE, "客户来电数（累计）")
    .setId("k50fcd85987486e161ac7df1")
    .bindDataset(DS)
    .setDescription("客户来电数（累计），口径：sum(customer_num)。注意：源表按周/日粒度去重，跨周累计存在重复计数，为近似值。")
    .addMetric(f("customer_num", { aggrType: AggrType.SUM, alias: "客户来电数" }));
kpiWeekRows.forEach(function (flt) { c2.addFilter(flt); });
registerCard(c2.build());

var c3 = createCard(ChartType.SINGLE_VALUE, "接通率")
    .setId("d8cfaa710a9bb91d67383391")
    .bindDataset(DS)
    .setDescription("接通率 = sum(answer_num)/sum(call_num)，由分子分母现算，口径稳定。")
    .addMetric(calcField("接通率", "SUM([answer_num])/SUM([call_num])", {
        calculationType: "aggregation",
        numberFormat: NumberFormat.percentage(1)
    }));
kpiWeekRows.forEach(function (flt) { c3.addFilter(flt); });
registerCard(c3.build());

var c4 = createCard(ChartType.SINGLE_VALUE, "30秒内接听占比")
    .setId("c4c9a003ed6da798cf406ab4")
    .bindDataset(DS)
    .setDescription("30秒内接听占比 = sum(answer_30s_num)/sum(call_num)，由分子分母现算。")
    .addMetric(calcField("30秒内接听占比", "SUM([answer_30s_num])/SUM([call_num])", {
        calculationType: "aggregation",
        numberFormat: NumberFormat.percentage(1)
    }));
kpiWeekRows.forEach(function (flt) { c4.addFilter(flt); });
registerCard(c4.build());

var c5 = createCard(ChartType.SINGLE_VALUE, "平均等待时长（秒）")
    .setId("kcb83fb14157788f53a110fd")
    .bindDataset(DS)
    .setDescription("每通来电平均等待时长 = sum(queue_duration_sum)/sum(call_num)，由分子分母现算。")
    .addMetric(calcField("平均等待时长(秒)", "SUM([queue_duration_sum])/SUM([call_num])", {
        calculationType: "aggregation"
    }));
kpiWeekRows.forEach(function (flt) { c5.addFilter(flt); });
registerCard(c5.build());

var c6 = createCard(ChartType.SINGLE_VALUE, "平均通话时长（秒）")
    .setId("v7f34d3a7a077bef7ffd56e6")
    .bindDataset(DS)
    .setDescription("每通对话平均持续时长 = sum(call_duration_sum)/sum(answer_num)，由分子分母现算。")
    .addMetric(calcField("平均通话时长(秒)", "SUM([call_duration_sum])/SUM([answer_num])", {
        calculationType: "aggregation"
    }));
kpiWeekRows.forEach(function (flt) { c6.addFilter(flt); });
registerCard(c6.build());
