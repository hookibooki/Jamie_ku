// 日报区：日粒度（stat_zone=ALL 且 stat_day<>ALL），比率用分子/分母 calcField
var dailyRows = [
    filterField(DS, "stat_zone", FilterType.EQ, ["ALL"]),
    filterField(DS, "stat_day", FilterType.NOT_IN, ["ALL"])
];

var c7 = createCard(ChartType.GROUPED_COLUMN, "每日来电与接通量")
    .setId("k85ceec1051e281f19ac7497")
    .bindDataset(DS)
    .setDescription("日粒度来电通数与接通通数对比，接通口径 call_duration>0，对应 stat_zone=ALL 的日行。")
    .addRow(f("stat_day", { alias: "日期" }))
    .addMetric(f("call_num", { aggrType: AggrType.SUM, alias: "来电通数" }))
    .addMetric(f("answer_num", { aggrType: AggrType.SUM, alias: "接通通数" }))
    .addSort(f("stat_day", { sortType: SortOrder.ASC }))
    .setDataLabel({ show: false });
dailyRows.forEach(function (flt) { c7.addFilter(flt); });
registerCard(c7.build());

var c8 = createCard(ChartType.BASIC_LINE, "每日30秒内接听占比趋势")
    .setId("j4c2215d55df69614ae345ed")
    .bindDataset(DS)
    .setDescription("日粒度30秒内接听占比趋势 = sum(answer_30s_num)/sum(call_num)，由分子分母现算，受维度变化不失真。")
    .addRow(f("stat_day", { alias: "日期" }))
    .addMetric(calcField("30秒内接听占比", "SUM([answer_30s_num])/SUM([call_num])", {
        calculationType: "aggregation",
        numberFormat: NumberFormat.percentage(1)
    }))
    .addSort(f("stat_day", { sortType: SortOrder.ASC }));
dailyRows.forEach(function (flt) { c8.addFilter(flt); });
registerCard(c8.build());

var c9 = createCard(ChartType.PIVOT_TABLE, "日报明细表")
    .setId("h9dce18443ba684d90891736")
    .bindDataset(DS)
    .setDescription("日粒度明细：来电、客户、接通、30秒接听、平均等待/通话时长。比率列均为分子/分母现算。")
    .addRow(f("stat_day", { alias: "日期" }))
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
    .addSort(f("stat_day", { sortType: SortOrder.DESC }));
dailyRows.forEach(function (flt) { c9.addFilter(flt); });
registerCard(c9.build());
