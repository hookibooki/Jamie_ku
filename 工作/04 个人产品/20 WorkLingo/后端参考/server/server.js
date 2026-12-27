import http from "node:http";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { buildDemoAssessment, demoDialogue, demoPlan } from "./lib/mock.js";
import { answerExplanationPrompt, assessmentPrompt, dialogueExplanationPrompt, dialoguePrompt, planPrompt } from "./lib/prompts.js";
import { answerExplanationSchema, assessmentSchema, dialogueExplanationSchema, dialogueSchema, planSchema } from "./lib/schemas.js";
import { transcribeAudio } from "./lib/openai.js";
import { synthesizeSpeech } from "./lib/speech.js";
import { providerCapabilities, structuredResponse } from "./lib/providers.js";
import { clampHistory, HttpError, optionalString, requireString } from "./lib/validation.js";
import { createPlanJobs } from "./lib/plan-jobs.js";
import { attachRealtime, realtimeEnabled } from "./lib/realtime.js";
import { parseProfile } from "./lib/profile.js";
import { travelDemoPlan, travelDemoDialogue } from "./lib/travel.js";
import { taskResult } from "./lib/task-result.js";

const port = Number(process.env.PORT || 8787);
const capabilities = providerCapabilities();
const liveMode = capabilities.text;
const planJobs = createPlanJobs();

async function generatePlan(profile) {
  const startedAt = Date.now();
  const data = liveMode ? await structuredResponse({
    prompt: planPrompt(profile, { allowWebSearch: capabilities.webSearch }),
    schema: planSchema,
    schemaName: "work_language_plan",
    ...(capabilities.webSearch && profile.targetType !== "travel" ? { tools: [{ type: "web_search", search_context_size: "low" }] } : {})
  }) : profile.targetType === "travel" ? travelDemoPlan(profile) : demoPlan;
  console.info(JSON.stringify({ event: "plan_generated", durationMs: Date.now() - startedAt, vocabularyCount: data.vocabulary?.length, phraseCount: data.phrases?.length, outputBytes: Buffer.byteLength(JSON.stringify(data)) }));
  return { mode: liveMode ? "live" : "demo", data };
}

function sendJson(res, status, body) {
  const payload = Buffer.from(JSON.stringify(body));
  res.writeHead(status, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": payload.length,
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers": "Content-Type",
    "Access-Control-Allow-Methods": "GET,POST,OPTIONS"
  });
  res.end(payload);
}

async function readJson(req, limit = 16 * 1024 * 1024) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw new HttpError(413, "请求内容过大");
    chunks.push(chunk);
  }
  if (!chunks.length) return {};
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    throw new HttpError(400, "请求不是有效 JSON");
  }
}

async function route(req, res) {
  const url = new URL(req.url, `http://${req.headers.host || "localhost"}`);
  if (req.method === "OPTIONS") return sendJson(res, 204, {});
  if (req.method === "GET" && url.pathname === "/api/health") {
    return sendJson(res, 200, {
      ok: true,
      mode: liveMode ? "live" : "demo",
      provider: capabilities.textProvider,
      courseTargetTypes: ["work", "travel"],
      capabilities: {
        text: capabilities.text,
        transcription: capabilities.transcription,
        speech: capabilities.speech,
        realtime: realtimeEnabled(),
        webSearch: capabilities.webSearch
      }
    });
  }
  if (req.method !== "POST") throw new HttpError(404, "接口不存在");
  const body = await readJson(req);

  if (url.pathname === "/api/plan-jobs") {
    const profile = parseProfile(body);
    const jobId = planJobs.start(String(req.headers["x-wx-openid"] || ""), () => generatePlan(profile));
    return sendJson(res, 202, { jobId, status: "pending" });
  }

  if (url.pathname === "/api/plan-jobs/status") {
    const jobId = requireString(body.jobId, "课程任务", 80);
    return sendJson(res, 200, planJobs.get(jobId, String(req.headers["x-wx-openid"] || "")));
  }

  if (url.pathname === "/api/plan") {
    const profile = parseProfile(body);
    return sendJson(res, 200, await generatePlan(profile));
  }

  if (url.pathname === "/api/dialogue") {
    const profile = parseProfile(body.profile || {});
    const scenario = body.scenario || demoPlan.scenario;
    const history = clampHistory(body.history);
    const userText = requireString(body.userText, "对话内容", 1200);
    const persona = body.persona && typeof body.persona === "object" ? {
      name: optionalString(body.persona.name, "AI 对话角色", 60),
      role: optionalString(body.persona.role, scenario.role || "工作伙伴", 100),
      style: optionalString(body.persona.style, "自然、专业", 300)
    } : null;
    const data = liveMode
      ? await structuredResponse({
          prompt: dialoguePrompt({ profile, scenario, history, userText, persona }),
          schema: dialogueSchema,
          schemaName: "work_language_dialogue"
        })
      : profile.targetType === "travel" ? travelDemoDialogue(userText, scenario) : demoDialogue(userText);
    return sendJson(res, 200, { mode: liveMode ? "live" : "demo", data });
  }

  if (url.pathname === "/api/assess") {
    const profile = parseProfile(body.profile || {});
    const scenario = body.scenario || demoPlan.scenario;
    const history = clampHistory(body.history, 30);
    if (history.length < 2) throw new HttpError(400, "至少完成一轮对话后再评估");
    const data = liveMode
      ? await structuredResponse({
          prompt: assessmentPrompt({ profile, scenario, history }),
          schema: assessmentSchema,
          schemaName: "work_language_assessment"
        })
      : buildDemoAssessment(history);
    return sendJson(res, 200, { mode: liveMode ? "live" : "demo", data: { ...data, taskResult: taskResult(data, scenario, history, liveMode) } });
  }

  if (url.pathname === "/api/explain-answer") {
    const question = body.question && typeof body.question === "object" ? body.question : {};
    const questionJson = JSON.stringify(question);
    if (questionJson.length > 8000) throw new HttpError(400, "题目内容过长");
    const userAnswer = optionalString(body.userAnswer, "", 1600);
    const attemptAnswers = Array.isArray(body.attemptAnswers)
      ? body.attemptAnswers.slice(0, 3).map((item) => optionalString(item, "", 1600))
      : [];
    const ruleAnalysis = optionalString(body.ruleAnalysis, "", 5000);
    const data = liveMode
      ? await structuredResponse({
          prompt: answerExplanationPrompt({ question, userAnswer, attemptAnswers, ruleAnalysis }),
          schema: answerExplanationSchema,
          schemaName: "work_language_answer_explanation"
        })
      : {
          explanation: (ruleAnalysis || "请结合题干上下文检查参考答案的沟通目的。").replace(/\s*\n+\s*/g, " "),
          highlights: [],
          examples: []
        };
    // Retain the old fields until existing experience versions are updated.
    return sendJson(res, 200, { mode: liveMode ? "live" : "demo", data: {
      ...data, verdict: "", diagnosis: data.explanation, correctUsage: "", alternativeComparison: "", nextTry: ""
    } });
  }

  if (url.pathname === "/api/explain-dialogue") {
    const text = requireString(body.text, "待解释句子", 2400);
    const targetLanguage = optionalString(body.targetLanguage, "英语", 50);
    const nativeLanguage = optionalString(body.nativeLanguage, "中文", 50);
    const scenarioTitle = optionalString(body.scenarioTitle, "职场沟通", 200);
    const data = liveMode
      ? await structuredResponse({
          prompt: dialogueExplanationPrompt({ text, targetLanguage, nativeLanguage, scenarioTitle }),
          schema: dialogueExplanationSchema,
          schemaName: "work_language_dialogue_explanation"
        })
      : {
          translation: "当前为演示模式，暂时无法生成可靠翻译。",
          explanation: "配置文本模型后，可按当前职场场景生成简洁说明。",
          keyPhrases: []
        };
    return sendJson(res, 200, { mode: liveMode ? "live" : "demo", data });
  }

  if (url.pathname === "/api/transcribe") {
    if (!capabilities.transcription) throw new HttpError(503, "当前未启用语音转写服务；文本模型密钥不能代替语音服务密钥");
    const base64 = requireString(body.audioBase64, "录音", 18 * 1024 * 1024);
    const mimeType = optionalString(body.mimeType, "audio/mp4", 80);
    const data = await transcribeAudio({
      base64,
      mimeType,
      language: optionalString(body.language, "", 12),
      prompt: optionalString(body.prompt, "", 500)
    });
    return sendJson(res, 200, { mode: "live", data });
  }

  if (url.pathname === "/api/speech") {
    if (!capabilities.speech) throw new HttpError(503, "当前未启用语音合成服务；请先配置独立的语音服务");
    const text = requireString(body.text, "语音文本", 4096);
    const audio = await synthesizeSpeech(text, {
      speechRole: optionalString(body.speechRole, "demo", 10),
      voice: optionalString(body.voice, "marin", 30),
      instructions: optionalString(body.instructions, "", 800)
    });
    return sendJson(res, 200, { mode: "live", data: { audioBase64: audio.toString("base64"), mimeType: "audio/mpeg" } });
  }

  throw new HttpError(404, "接口不存在");
}

export const server = http.createServer((req, res) => {
  route(req, res).catch((error) => {
    const status = error.status || 500;
    console.error(error);
    sendJson(res, status, { error: status === 500 ? "服务暂时不可用" : error.message, detail: liveMode && status === 500 ? error.message : undefined });
  });
});

attachRealtime(server);

const isMainModule = process.argv[1]
  && path.resolve(fileURLToPath(import.meta.url)) === path.resolve(process.argv[1]);

if (isMainModule) {
  server.listen(port, () => console.log(`WorkLingo API listening on http://127.0.0.1:${port} (${capabilities.textProvider} text; ${capabilities.speech ? "audio enabled" : "audio disabled"})`));
}

