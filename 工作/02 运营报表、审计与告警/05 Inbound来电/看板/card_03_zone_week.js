// 时区分布 + 周报汇总
// 时区分布：明细时区行（stat_day<>ALL 且 stat_zone<>ALL），跨全部日期累计
var c10 = createCard(ChartType.BASIC_BAR, "时区来电分布（Z1~Z12）")
    .setId("hfd80ec7d12e60e3b6900b53")
    .bindDataset(DS)
    .setDescription("各时区（每2小时一段，Z1~Z12）来电通数分布，跨全部日期累计，用于识别来电高峰时段。")
    .addRow(f("stat_zone", { alias: "时区" }))
    .addMetric(f("call_num", { aggrType: AggrType.SUM, alias: "来电通数" }))
    .addSort(f("call_num", { aggrType: AggrType.SUM, sortType: SortOrder.DESC }))
    .setDataLabel({ show: true, showNumber: true })
    .addFilter(filterField(DS, "stat_day", FilterType.NOT_IN, ["ALL"]))
    .addFilter(filterField(DS, "stat_zone", FilterType.NOT_IN, ["ALL"]));
registerCard(c10.build());

// 周报汇总：周汇总行（stat_day=ALL 且 stat_zone=ALL），每周一行，比率现算
var weekRows = [
    filterField(DS, "stat_day", FilterType.EQ, ["ALL"]),
    filterField(DS, "stat_zone", FilterType.EQ, ["ALL"])
];

var c11 = createCard(ChartType.PIVOT_TABLE, "周报汇总表")
    .setId("q20c6be57cf35ced5e0e5a34")
    .bindDataset(DS)
    .setDescription("周粒度汇总（自然周，周一~周日）：来电、客户、接通、30秒接听、平均等待/通话时长。比率列均为分子/分母现算。")
    .addRow(f("stat_week", { alias: "自然周" }))
    .addMetric(f("call_num", { aggrType: AggrType.SUM, alias: "来电通数" }))
    .addMetric(f("customer_num", { aggrType: AggrType.SUM, alias: "客户来电数" }))
    .addMetric(f("answer_num", { aggrType: AggrType.SUM, alias: "接通通数" }))
    .addMetric(calcField("接通率", "SUM([answer_num])/SUM([call_num])", {
        calculationType: "aggregation", numberFormat: NumberFormat.percentage(1)
    }))
    .addMetric(f("answer_30s_num", { aggrType: AggrType.SUM, alias: "30秒内接听通数" }))
    .addMetric(calcField("30秒内接听占比", "SUM([answer_30s_num])/SUM([call_num])", {
        calculationType: "aggregation", numberFormat: NumberFormat.percentage(1)
    }))
    .addMetric(calcField("平均等待时长(秒)", "SUM([queue_duration_sum])/SUM([call_num])", {
        calculationType: "aggregation"
    }))
    .addMetric(calcField("平均通话时长(秒)", "SUM([call_duration_sum])/SUM([answer_num])", {
        calculationType: "aggregation"
    }))
    .addSort(f("stat_week", { sortType: SortOrder.DESC }));
weekRows.forEach(function (flt) { c11.addFilter(flt); });
registerCard(c11.build());
