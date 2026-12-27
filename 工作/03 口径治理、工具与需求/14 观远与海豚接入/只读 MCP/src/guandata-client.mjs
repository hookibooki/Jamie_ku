import { createUsageGovernor, UsageGovernorError } from "./usage-governor.mjs";

const ALLOWED_ORIGIN = "https://bi.j3tcredit.com";
const DEFAULT_TIMEOUT_MS = 15_000;
const DEFAULT_MAX_RESPONSE_BYTES = 8 * 1024 * 1024;
const MAX_PAGE_QUERY_LENGTH = 100;
const MAX_PAGE_LIMIT = 50;
const MAX_DATASET_LIMIT = 100;
const RESOURCE_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;

export class GuandataClientError extends Error {
  constructor(message, options = {}) {
    super(message, options);
    this.name = "GuandataClientError";
  }
}

function requireEnvironment(env) {
  const rawBaseUrl = env.GUANDATA_BASE_URL?.trim();
  const token = env.GUANDATA_APP_TOKEN?.trim();

  if (!rawBaseUrl) {
    throw new GuandataClientError("缺少 GUANDATA_BASE_URL 环境变量。");
  }
  if (!token) {
    throw new GuandataClientError("缺少 GUANDATA_APP_TOKEN 环境变量。");
  }
  if (token.length > 4096 || /[\r\n]/u.test(token)) {
    throw new GuandataClientError("GUANDATA_APP_TOKEN 格式无效。");
  }

  let baseUrl;
  try {
    baseUrl = new URL(rawBaseUrl);
  } catch {
    throw new GuandataClientError("GUANDATA_BASE_URL 不是有效 URL。");
  }

  if (
    baseUrl.origin !== ALLOWED_ORIGIN ||
    baseUrl.username ||
    baseUrl.password ||
    baseUrl.pathname !== "/" ||
    baseUrl.search ||
    baseUrl.hash
  ) {
    throw new GuandataClientError(
      `GUANDATA_BASE_URL 必须严格设置为 ${ALLOWED_ORIGIN}。`,
    );
  }

  return { baseUrl, token };
}

function requireInteger(value, name, minimum, maximum) {
  if (!Number.isInteger(value) || value < minimum || value > maximum) {
    throw new GuandataClientError(
      `${name} 必须是 ${minimum} 到 ${maximum} 之间的整数。`,
    );
  }
  return value;
}

function requireResourceId(value, name) {
  if (typeof value !== "string" || !RESOURCE_ID_PATTERN.test(value)) {
    throw new GuandataClientError(`${name} 格式无效。`);
  }
  return value;
}

function requirePageQuery(value) {
  if (typeof value !== "string") {
    throw new GuandataClientError("query 必须是字符串。");
  }
  const query = value.trim();
  if (!query || query.length > MAX_PAGE_QUERY_LENGTH) {
    throw new GuandataClientError(
      `query 长度必须在 1 到 ${MAX_PAGE_QUERY_LENGTH} 个字符之间。`,
    );
  }
  return query;
}

function sanitizeRemoteMessage(value, token) {
  if (typeof value !== "string") {
    return "观远 BI 返回失败。";
  }
  const withoutToken = value.split(token).join("[REDACTED]");
  return withoutToken.replace(/[\r\n]+/gu, " ").slice(0, 300);
}

async function readJsonWithLimit(response, maximumBytes, signal) {
  const declaredLength = Number(response.headers.get("content-length"));
  if (Number.isFinite(declaredLength) && declaredLength > maximumBytes) {
    throw new GuandataClientError("观远 BI 响应超过大小限制。");
  }

  if (!response.body) {
    throw new GuandataClientError("观远 BI 返回空响应。");
  }

  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let byteCount = 0;
  let text = "";

  try {
    while (true) {
      if (signal.aborted) {
        throw signal.reason;
      }
      const { done, value } = await reader.read();
      if (done) break;
      byteCount += value.byteLength;
      if (byteCount > maximumBytes) {
        await reader.cancel();
        throw new GuandataClientError("观远 BI 响应超过大小限制。");
      }
      text += decoder.decode(value, { stream: true });
    }
    text += decoder.decode();
  } finally {
    reader.releaseLock();
  }

  try {
    return JSON.parse(text);
  } catch {
    throw new GuandataClientError("观远 BI 返回了无效 JSON。");
  }
}

export function createGuandataClient({
  env = process.env,
  fetchImpl = globalThis.fetch,
  timeoutMs = DEFAULT_TIMEOUT_MS,
  maxResponseBytes = DEFAULT_MAX_RESPONSE_BYTES,
  usageGovernor = createUsageGovernor({ env }),
} = {}) {
  if (typeof fetchImpl !== "function") {
    throw new GuandataClientError("当前 Node.js 运行时不支持 fetch。");
  }
  requireInteger(timeoutMs, "timeoutMs", 1, 60_000);
  requireInteger(maxResponseBytes, "maxResponseBytes", 1024, 32 * 1024 * 1024);

  const { baseUrl, token } = requireEnvironment(env);

  async function request(
    path,
    { method, operation, query, body, tokenInHeader = false },
  ) {
    const url = new URL(path, baseUrl);
    if (url.origin !== ALLOWED_ORIGIN) {
      throw new GuandataClientError("请求目标不在允许的观远 BI 域名内。");
    }
    for (const [key, value] of Object.entries(query ?? {})) {
      url.searchParams.set(key, String(value));
    }

    const controller = new AbortController();
    const timer = setTimeout(
      () => controller.abort(new Error("request timeout")),
      timeoutMs,
    );
    timer.unref?.();

    const headers = { Accept: "application/json" };
    let serializedBody;
    if (tokenInHeader) {
      headers.token = token;
    } else {
      headers["Content-Type"] = "application/json";
      serializedBody = JSON.stringify({ token, ...body });
    }

    let ticket;
    try {
      ticket = await usageGovernor.begin(operation);
      const response = await fetchImpl(url, {
        method,
        headers,
        body: serializedBody,
        redirect: "manual",
        signal: controller.signal,
      });

      if (response.status >= 300 && response.status < 400) {
        throw new GuandataClientError("观远 BI 返回了不允许的重定向。");
      }
      if (!response.ok) {
        throw new GuandataClientError(`观远 BI HTTP 请求失败（${response.status}）。`);
      }

      const payload = await readJsonWithLimit(
        response,
        maxResponseBytes,
        controller.signal,
      );
      if (payload?.result !== "ok") {
        throw new GuandataClientError(
          sanitizeRemoteMessage(payload?.error?.message, token),
        );
      }
      await usageGovernor.succeed(ticket);
      ticket = undefined;
      return payload.response;
    } catch (error) {
      if (error instanceof UsageGovernorError) {
        throw new GuandataClientError(error.message, { cause: error });
      }
      if (ticket) {
        let reason = "unknown";
        if (controller.signal.aborted) reason = "timeout";
        else if (error instanceof GuandataClientError) {
          reason = error.message.includes("HTTP") ? "http" : "remote";
        } else if (error instanceof SyntaxError) reason = "response";
        else reason = "network";
        try {
          await usageGovernor.fail(ticket, reason);
        } catch (governorError) {
          throw new GuandataClientError(governorError.message, {
            cause: governorError,
          });
        }
      }
      if (error instanceof GuandataClientError) throw error;
      if (controller.signal.aborted) {
        throw new GuandataClientError("观远 BI 请求超时。", { cause: error });
      }
      throw new GuandataClientError("无法连接观远 BI。", { cause: error });
    } finally {
      clearTimeout(timer);
    }
  }

  return Object.freeze({
    async searchPages({ query, offset = 0, limit = 20 }) {
      const response = await request("/public-api/page/search", {
        method: "POST",
        operation: "page.search",
        query: {
          q: requirePageQuery(query),
          offset: requireInteger(offset, "offset", 0, 1_000_000),
          limit: requireInteger(limit, "limit", 1, MAX_PAGE_LIMIT),
        },
      });
      if (!response || !Number.isInteger(response.total) || !Array.isArray(response.list)) {
        throw new GuandataClientError("页面搜索响应结构无效。");
      }
      return response;
    },

    async getPage({ pageId }) {
      const safePageId = requireResourceId(pageId, "pageId");
      const response = await request(`/public-api/page/${safePageId}`, {
        method: "GET",
        operation: "page.get",
        tokenInHeader: true,
      });
      if (!response || typeof response !== "object" || Array.isArray(response)) {
        throw new GuandataClientError("页面详情响应结构无效。");
      }
      return response;
    },

    async searchDatasets({ query = "", limit = 20 } = {}) {
      if (typeof query !== "string" || query.length > 100) {
        throw new GuandataClientError("query 必须是不超过 100 个字符的字符串。");
      }
      const safeLimit = requireInteger(limit, "limit", 1, MAX_DATASET_LIMIT);
      const response = await request("/public-api/data-source/list", {
        method: "POST",
        operation: "dataset.search",
      });
      if (!Array.isArray(response)) {
        throw new GuandataClientError("数据集清单响应结构无效。");
      }

      const normalizedQuery = query.trim().toLocaleLowerCase("zh-CN");
      const matches = normalizedQuery
        ? response.filter((dataset) =>
            [dataset?.name, dataset?.dsId].some(
              (value) =>
                typeof value === "string" &&
                value.toLocaleLowerCase("zh-CN").includes(normalizedQuery),
            ),
          )
        : response;

      return {
        total: matches.length,
        list: matches.slice(0, safeLimit),
      };
    },
  });
}
