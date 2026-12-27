import { HttpError, requireString, optionalString } from "./validation.js";
export const travelScenes = {
  hotel: "酒店入住", food: "餐厅点餐", transport: "交通问路", airport: "机场交流", shopping: "购物沟通"
};
export function parseProfile(body = {}) {
  const targetType = body.targetType || "work";
  if (!["work", "travel"].includes(targetType)) throw new HttpError(400, "当前仅支持职场沟通和旅行交流，备考训练尚未开放");
  const dailyMinutes = body.dailyMinutes === undefined ? 20 : Number(body.dailyMinutes);
  if (!Number.isFinite(dailyMinutes) || dailyMinutes < 5 || dailyMinutes > 60) throw new HttpError(400, "学习时间应在 5—60 分钟之间");
  const common = {
    targetType, nativeLanguage: optionalString(body.nativeLanguage, "中文", 50), targetLanguage: optionalString(body.targetLanguage, "英语", 50),
    currentLevel: optionalString(body.currentLevel, "基础", 100), goal: requireString(body.goal, "本轮目标", 600), dailyMinutes
  };
  if (targetType === "work") return { ...common, jobTitle: requireString(body.jobTitle, "行业/岗位", 120), workDescription: requireString(body.workDescription, "工作内容", 1600), audience: optionalString(body.audience, "同事和客户", 300) };
  if (!Array.isArray(body.travelScenes) || body.travelScenes.length < 1 || body.travelScenes.length > 5 || body.travelScenes.some(key => !Object.hasOwn(travelScenes, key))) throw new HttpError(400, "请至少选择一个已支持的旅行场景");
  const departureDate = optionalString(body.departureDate, "", 10);
  if (departureDate && (!/^\d{4}-\d{2}-\d{2}$/.test(departureDate) || Number.isNaN(Date.parse(departureDate)) || new Date(departureDate).toISOString().slice(0, 10) !== departureDate)) throw new HttpError(400, "出发日期无效，也可以留空");
  return { ...common, destination: optionalString(body.destination, "", 120), departureDate, travelScenes: [...new Set(body.travelScenes)] };
}
