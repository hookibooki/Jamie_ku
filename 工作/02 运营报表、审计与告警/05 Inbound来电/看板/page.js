var page = createPage("Inbound call cashboard")
    .setId("d92606ea99d4bed0cbededb7")
    .setDescription("Inbound 呼入分析仪表板：来电量、接通率、30秒接听占比、平均等待/通话时长，支持日报表与周报表两个视角。数据源：dw_ops.dws_ops_inbound_call_agg（数据集 bi_inbound_call_agg）。")
    .setBackgroundColor("#f5f5f5")
    .setCardMargin(8)
    // KPI 行：6 张单值卡（12 列栅格）
    .addRow([
        { card: 0, w: 2 }, { card: 1, w: 2 }, { card: 2, w: 2 },
        { card: 3, w: 2 }, { card: 4, w: 2 }, { card: 5, w: 2 }
    ], 3)
    // 日报区：趋势 + 占比趋势
    .addRow([{ card: 6, w: 6 }, { card: 7, w: 6 }], 8)
    // 日报明细 + 时区分布
    .addRow([{ card: 8, w: 8 }, { card: 9, w: 4 }], 8)
    // 周报汇总
    .addFullWidthCard(10, 8);

registerPage(page.build());
