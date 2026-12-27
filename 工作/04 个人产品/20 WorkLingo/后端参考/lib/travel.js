// Original demonstration material, not a real booking, exam source or live travel advice.
const scenes = {
  hotel: { title: "办理入住确认预订", role: "酒店前台", noun: "reservation", meaning: "预订", lines: [
    ["I have a reservation under the name Alex.", "我有一份以 Alex 名义登记的预订。", "What name is the reservation under?", "预订登记的是什么姓名？"],
    ["Could you check my reservation again?", "您可以再查一下我的预订吗？", "I cannot find your booking yet.", "我暂时没有查到您的预订。"],
    ["What time is check-out?", "几点退房？", "Do you have any questions about your stay?", "关于入住，您还有什么问题吗？"]
  ], criteria: ["说明已有预订", "回应核对请求", "确认入住信息"] },
  food: { title: "点餐并请求结账", role: "餐厅服务员", noun: "menu", meaning: "菜单", lines: [
    ["Could I see the menu, please?", "可以给我看一下菜单吗？", "Are you ready to order?", "您准备好点餐了吗？"],
    ["I would like this dish, please.", "我想要这道菜，谢谢。", "What would you like to eat?", "您想吃什么？"],
    ["Could I have the bill, please?", "请给我账单好吗？", "Is there anything else you need?", "您还需要什么吗？"]
  ], criteria: ["提出点餐需求", "回应服务员", "请求结账"] },
  transport: { title: "问路并确认方向", role: "车站工作人员", noun: "station", meaning: "车站", lines: [
    ["How do I get to the station?", "去车站怎么走？", "Where would you like to go?", "您想去哪里？"],
    ["Does this train stop at the city centre?", "这趟列车在市中心停吗？", "Which stop are you looking for?", "您想找哪一站？"],
    ["Could you show me on the map?", "您能在地图上指给我看吗？", "Do you understand the directions?", "您明白这个路线了吗？"]
  ], criteria: ["说明目的地", "确认交通方向", "没听清时澄清"] },
  airport: { title: "问登机口并确认队伍", role: "机场工作人员", noun: "gate", meaning: "登机口", lines: [
    ["Where is the gate for this flight?", "这趟航班的登机口在哪里？", "How can I help you?", "我能帮您什么？"],
    ["Is this the right queue for check-in?", "这是办理值机的队伍吗？", "What are you looking for?", "您在找什么？"],
    ["Could you speak more slowly, please?", "请您说慢一点好吗？", "Did you catch that?", "您刚才听清了吗？"]
  ], criteria: ["说明查询需求", "核对相关位置", "主动请求澄清"] },
  shopping: { title: "询价并确认尺码", role: "商店店员", noun: "size", meaning: "尺码", lines: [
    ["Do you have this in a smaller size?", "这个有小一点的尺码吗？", "Which size would you like?", "您想要什么尺码？"],
    ["How much does this cost?", "这个多少钱？", "Which item are you interested in?", "您对哪件商品感兴趣？"],
    ["Can I pay by card?", "可以刷卡吗？", "How would you like to pay?", "您想用什么方式付款？"]
  ], criteria: ["说明商品需求", "确认价格尺码", "询问付款方式"] }
};
export function travelDemoPlan(profile) {
  const scene = scenes[profile.travelScenes?.[0]] || scenes.hotel;
  const phrases = scene.lines.map(([text, meaning, before, translation]) => ({
    text, meaning, scenarios: [scene.title], linkedVocabulary: [scene.noun].filter(term => text.toLowerCase().includes(term)),
    meaningVariants: [{ text, translation: meaning }], spokenVariants: [{ text, translation: meaning }], writtenVariants: [{ text, translation: meaning }],
    contextDialogue: [{ role: scene.role, text: before, translation, note: "" }, { role: "You", text, translation: meaning, note: "" }],
    masteryCheck: { cloze: { prompt: text.replace(text.match(/[A-Za-z]{4,}/)?.[0] || "please", "_____"), answer: text.match(/[A-Za-z]{4,}/)?.[0] || "please", audioText: text }, voice: { meaning, target: text }, context: { before, question: "选择合适回应", options: [text, "My favourite colour is green.", "I enjoy reading at home."], correctIndex: 0 } }
  }));
  return {
    profileSummary: "原创旅行演示课程，非个性化生成", stageGoal: profile.goal,
    vocabulary: [ [scene.noun, scene.meaning], ["please", "请"], ["help", "帮助"] ].map(([term, meaning]) => {
      const example = phrases.find(p => p.text.toLowerCase().includes(term))?.text || (term === "please" ? "Could you repeat that, please?" : "Could you help me?");
      return { term, meaning, phonetic: "", register: "中性", collocations: [], example, confusion: "结合当前场景理解词义。", source: { title: "原创演示例句", url: "", note: "未使用外部来源，演示练习", excerpt: example, sourceType: "teaching-example", publishedAt: "" } };
    }),
    phrases, scenario: { title: scene.title, role: scene.role, situation: `你作为旅行者，与${scene.role}进行模拟交流。使用虚构姓名，不提供真实订单信息。`, successCriteria: scene.criteria }
  };
}
export function travelDemoDialogue(userText, scenario) {
  const help = /[\u3400-\u9fff]/.test(userText);
  return { assistant: help ? "可以先说：Could you help me, please? 这是演示回复，真实场景互动需要配置文本服务。" : "Could you tell me a little more about what you need?", turnType: help ? "language_help" : "roleplay_reply", countsAsEvidence: false, immediateCorrection: "", delayedFeedback: [], targetLanguageHelp: "", evidence: { vocabularyUsed: [], criteriaMet: [] }, nextPrompt: scenario?.title || "旅行演示" };
}
