import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import { readFileSync, readdirSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

const source = readFileSync("Extension/background.js", "utf8");
const manifest = JSON.parse(readFileSync("Extension/manifest.json", "utf8"));
const host = JSON.parse(readFileSync("Packaging/NativeHost.json", "utf8"));
const page = { id: 5, active: true, windowId: 9, url: "https://example.test:8443/login?private=1" };
const doc = "35B60FECBD5A4F1FA44759E921A70B94";

test("manifest grants no passive or site-wide access and pins one extension", () => {
  const digest = createHash("sha256").update(Buffer.from(manifest.key, "base64")).digest("hex");
  const id = digest.slice(0, 32).replace(/./g, x => String.fromCharCode(97 + parseInt(x, 16)));
  assert.deepEqual(host.allowed_origins, ["chrome-extension://" + id + "/"]);
  assert.equal(host.type, "stdio");
  assert.equal(manifest.manifest_version, 3);
  assert.deepEqual(manifest.permissions.sort(), ["activeTab", "nativeMessaging", "scripting"]);
  for (const key of ["host_permissions", "content_scripts", "optional_host_permissions",
                     "externally_connectable", "web_accessible_resources", "optional_permissions"]) {
    assert(!(key in manifest));
  }
  assert.deepEqual(Object.keys(manifest.commands), ["_execute_action"]);
  assert.deepEqual(readdirSync("Extension").filter(f => f.endsWith(".js")), ["background.js"]);
  assert(source.split("\n").length < 300);
  assert(!/\b(fetch|XMLHttpRequest|WebSocket|console|localStorage|submit|requestSubmit)\s*[(.]/.test(source));
});

// A fake browser clock and APIs let us change state between consecutive Chrome API calls.
function worker({ mutate = () => {}, beforeReply = () => {}, onInject = () => {} } = {}) {
  const log = [];
  const tab = { ...page };
  const win = { focused: true, id: tab.windowId };
  let now = 1000000;
  let action;
  const runtime = {
    connectNative(name) {
      assert.equal(name, host.name);
      let respond;
      let drop;
      return {
        onDisconnect: { addListener(callback) { drop = callback; } },
        onMessage: { addListener(callback) { respond = callback; } },
        postMessage(request) {
          log.push({ request });
          const reply = {
            requestId: request.requestId, origin: request.origin, documentId: request.documentId,
            username: "tester", password: "test-only", expiresInSeconds: 3, issuedAtMs: now,
          };
          mutate(reply);
          beforeReply({ tab, win, drop });
          respond(reply);
          respond(reply); // A second frame must never cause a second fill.
        },
        disconnect() { log.push({ disconnect: true }); },
      };
    },
  };
  const chrome = {
    runtime,
    tabs: { async get() { return { ...tab }; } },
    windows: { async getLastFocused() { return { ...win }; } },
    action: {
      onClicked: { addListener(callback) { assert(!action); action = callback; } },
      async setBadgeText() {},
    },
    scripting: {
      async executeScript({ target, args, world }) {
        log.push({ target, args, world });
        const result = { frameId: 0, documentId: doc, result: true };
        const pass = log.filter(entry => entry.target).length;
        onInject({ result, pass, tab, win, advance: ms => { now += ms; } });
        return [result];
      },
    },
  };
  const context = { chrome, crypto: { randomUUID }, URL, Date: { now: () => now },
                    setTimeout() {}, clearTimeout() {} };
  vm.runInNewContext(source, context);
  assert.equal(log.length, 0);
  const calls = () => JSON.parse(JSON.stringify(log));
  const secrets = () => calls().filter(x => x.args?.[1]);
  return { log, calls, secrets, click: (current = page) => action(current) };
}

test("one request and one credential injection restricted to the original document", async () => {
  const mock = worker();
  await Promise.all([mock.click(), mock.click()]);
  const log = mock.calls();
  const requests = log.filter(step => step.request);
  assert.equal(requests.length, 1);
  const { request } = requests[0];
  assert.match(request.requestId, /^[a-f0-9-]{36}$/);
  assert.deepEqual(request, { operation: "requestFill", origin: "https://example.test:8443",
                              documentId: doc, requestId: request.requestId });
  assert.equal(log.filter(entry => entry.disconnect).length, 1);
  assert.equal(mock.secrets().length, 1);
  assert.deepEqual(mock.secrets()[0].target, { tabId: page.id, documentIds: [doc] });
  assert(log.filter(e => e.target).every(e => e.world === "ISOLATED"));
  assert.equal(log.filter(e => e.args && !e.args[1]).length, 2);
});

test("reject non-HTTPS or pending pages before any injection", async () => {
  for (const url of ["http://example.test", "data:text/html,hi", "blob:https://example.test/a",
                     "file:///site", "chrome://settings", "https://name@host.test", "invalid"]) {
    const mock = worker();
    await mock.click({ ...page, url });
    assert.equal(mock.log.length, 0);
  }
  const mock = worker();
  await mock.click({ ...page, active: false });
  await mock.click({ ...page, pendingUrl: page.url });
  assert.equal(mock.log.length, 0);
});

test("reply must match the request and have a fresh, fixed lifetime", async () => {
  for (const change of [
    { requestId: "wrong" }, { origin: "https://example.test" }, { documentId: "another" },
    { expiresInSeconds: 4 }, { expiresInSeconds: "3" }, { issuedAtMs: 1000001 },
    { issuedAtMs: 997000 }, { issuedAtMs: 0 }, { issuedAtMs: NaN }, { username: "" },
    { password: "" }, { password: null }, { password: "bad\n" }, { password: "x".repeat(8193) },
  ]) {
    const mock = worker({ mutate: reply => Object.assign(reply, change) });
    await mock.click();
    assert.equal(mock.secrets().length, 0);
  }
});

test("discard if the target changed after the second preflight", async () => {
  for (const change of [
    ({ tab }) => { tab.active = false; }, ({ tab }) => { tab.windowId += 1; },
    ({ tab }) => { tab.pendingUrl = page.url; }, ({ win }) => { win.focused = false; },
    ({ win }) => { win.id += 1; }, ({ tab }) => { tab.url = "https://example.test"; },
    ({ result }) => { result.documentId = "different"; }, ({ result }) => { result.frameId = 1; },
    ({ result }) => { result.result = false; }, ({ advance }) => advance(3000),
  ]) {
    const mock = worker({ onInject: event => { if (event.pass === 2) change(event); } });
    await mock.click();
    assert.equal(mock.secrets().length, 0);
  }
});

test("a disconnected port cannot be reused", async () => {
  const mock = worker({ beforeReply: ({ drop }) => drop() });
  await mock.click();
  assert.equal(mock.secrets().length, 0);
});
