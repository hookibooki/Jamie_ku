import assert from "node:assert/strict";
import test from "node:test";

import {
  createGuandataClient,
  GuandataClientError,
} from "../src/guandata-client.mjs";
import { UsageGovernorError } from "../src/usage-governor.mjs";

const TEST_ENV = Object.freeze({
  GUANDATA_BASE_URL: "https://bi.j3tcredit.com",
  GUANDATA_APP_TOKEN: "test-application-token",
});

const NOOP_USAGE_GOVERNOR = Object.freeze({
  begin: async (operation) => ({ id: "test", operation }),
  succeed: async () => {},
  fail: async () => {},
});

function createTestClient(options) {
  return createGuandataClient({
    usageGovernor: NOOP_USAGE_GOVERNOR,
    ...options,
  });
}

function jsonResponse(payload, init = {}) {
  return new Response(JSON.stringify(payload), {
    status: init.status ?? 200,
    headers: {
      "content-type": "application/json",
      ...init.headers,
    },
  });
}

test("拒绝非白名单 BI 地址", () => {
  assert.throws(
    () =>
      createTestClient({
        env: {
          ...TEST_ENV,
          GUANDATA_BASE_URL: "https://example.com",
        },
        fetchImpl: async () => assert.fail("不应发起请求"),
      }),
    /必须严格设置/u,
  );
});

test("searchPages 仅调用固定搜索端点并把 Token 放入请求体", async () => {
  let callCount = 0;
  const client = createTestClient({
    env: TEST_ENV,
    fetchImpl: async (url, init) => {
      callCount += 1;
      assert.equal(url.origin, "https://bi.j3tcredit.com");
      assert.equal(url.pathname, "/public-api/page/search");
      assert.equal(url.searchParams.get("q"), "经营看板");
      assert.equal(url.searchParams.get("offset"), "10");
      assert.equal(url.searchParams.get("limit"), "5");
      assert.equal(init.method, "POST");
      assert.equal(init.redirect, "manual");
      assert.equal(init.headers.token, undefined);
      assert.deepEqual(JSON.parse(init.body), {
        token: TEST_ENV.GUANDATA_APP_TOKEN,
      });
      return jsonResponse({
        result: "ok",
        response: { total: 1, list: [{ pgId: "page1", name: "经营看板" }] },
      });
    },
  });

  const result = await client.searchPages({
    query: "经营看板",
    offset: 10,
    limit: 5,
  });

  assert.equal(callCount, 1);
  assert.equal(result.total, 1);
  assert.equal(result.list[0].pgId, "page1");
});

test("getPage 校验页面 ID 并把 Token 放入请求头", async () => {
  let callCount = 0;
  const client = createTestClient({
    env: TEST_ENV,
    fetchImpl: async (url, init) => {
      callCount += 1;
      assert.equal(url.pathname, "/public-api/page/page_123");
      assert.equal(init.method, "GET");
      assert.equal(init.headers.token, TEST_ENV.GUANDATA_APP_TOKEN);
      assert.equal(init.body, undefined);
      return jsonResponse({
        result: "ok",
        response: { pgId: "page_123", pgType: "PAGE", cards: [], dsInfos: [] },
      });
    },
  });

  await assert.rejects(
    client.getPage({ pageId: "../admin" }),
    /pageId 格式无效/u,
  );
  assert.equal(callCount, 0);

  const result = await client.getPage({ pageId: "page_123" });
  assert.equal(callCount, 1);
  assert.equal(result.pgId, "page_123");
});

test("searchDatasets 在本地过滤并限制返回数量", async () => {
  const client = createTestClient({
    env: TEST_ENV,
    fetchImpl: async (url, init) => {
      assert.equal(url.pathname, "/public-api/data-source/list");
      assert.equal(init.method, "POST");
      return jsonResponse({
        result: "ok",
        response: [
          { dsId: "ds-1", name: "Loan Daily", status: "FINISHED" },
          { dsId: "ds-2", name: "Loan Monthly", status: "FINISHED" },
          { dsId: "ds-3", name: "Marketing", status: "FINISHED" },
        ],
      });
    },
  });

  const result = await client.searchDatasets({ query: "loan", limit: 1 });
  assert.equal(result.total, 2);
  assert.deepEqual(result.list.map((item) => item.dsId), ["ds-1"]);
});

test("拒绝重定向与超大响应", async (t) => {
  await t.test("重定向", async () => {
    const client = createTestClient({
      env: TEST_ENV,
      fetchImpl: async () =>
        new Response(null, {
          status: 302,
          headers: { location: "https://example.com/collect" },
        }),
    });
    await assert.rejects(
      client.searchPages({ query: "测试" }),
      /不允许的重定向/u,
    );
  });

  await t.test("超大响应", async () => {
    const client = createTestClient({
      env: TEST_ENV,
      maxResponseBytes: 1024,
      fetchImpl: async () =>
        jsonResponse(
          { result: "ok", response: [] },
          { headers: { "content-length": "2048" } },
        ),
    });
    await assert.rejects(
      client.searchDatasets(),
      /超过大小限制/u,
    );
  });
});

test("远端错误不会泄露 Token", async () => {
  const client = createTestClient({
    env: TEST_ENV,
    fetchImpl: async () =>
      jsonResponse({
        result: "fail",
        error: { message: `invalid token ${TEST_ENV.GUANDATA_APP_TOKEN}` },
      }),
  });

  await assert.rejects(
    client.searchPages({ query: "测试" }),
    (error) => {
      assert.ok(error instanceof GuandataClientError);
      assert.equal(error.message.includes(TEST_ENV.GUANDATA_APP_TOKEN), false);
      assert.equal(error.message.includes("[REDACTED]"), true);
      return true;
    },
  );
});

test("治理模块在请求前阻断时不会调用观远接口", async () => {
  let fetchCalled = false;
  const client = createGuandataClient({
    env: TEST_ENV,
    usageGovernor: {
      begin: async () => {
        throw new UsageGovernorError("本地预算已用完。");
      },
    },
    fetchImpl: async () => {
      fetchCalled = true;
      return jsonResponse({ result: "ok", response: [] });
    },
  });

  await assert.rejects(client.searchDatasets(), /本地预算已用完/u);
  assert.equal(fetchCalled, false);
});

test("只有观远成功响应会提交一次成功调用计数", async () => {
  const events = [];
  const usageGovernor = {
    begin: async (operation) => {
      events.push(["begin", operation]);
      return { id: "ticket-1", operation };
    },
    succeed: async (ticket) => events.push(["success", ticket.operation]),
    fail: async (ticket, reason) => events.push(["failed", ticket.operation, reason]),
  };
  const client = createGuandataClient({
    env: TEST_ENV,
    usageGovernor,
    fetchImpl: async () =>
      jsonResponse({ result: "ok", response: { total: 0, list: [] } }),
  });

  await client.searchPages({ query: "测试" });
  assert.deepEqual(events, [
    ["begin", "page.search"],
    ["success", "page.search"],
  ]);
});
