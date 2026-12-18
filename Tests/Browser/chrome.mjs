// Integration test using a disposable Chrome profile and a debugging pipe, never a TCP port.
// Fetch.fulfillRequest supplies the documents from memory. No test site or server is needed.
import { strict as assert } from "node:assert";
import { spawn, execFileSync } from "node:child_process";
import { once } from "node:events";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const root = mkdtempSync(join(tmpdir(), "drawbridge-browser-"));
const chrome = process.env.CHROME_BIN ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const host = join(root, "Fixture");
const launch = join(root, "launch");
const marker = join(root, "request");
const release = join(root, "release");
const id = "bhiijimlglfgfnpfmmdfillcfchomkjc";
const extensionOrigin = `chrome-extension://${id}`;
const profile = join(root, "profile");
const hosts = join(profile, "NativeMessagingHosts");
const name = "io.github.ttulttul.drawbridge";
mkdirSync(hosts, { recursive: true });
writeFileSync(join(hosts, name + ".json"), JSON.stringify({
  name, description: "Synthetic browser test", path: host, type: "stdio",
  allowed_origins: [extensionOrigin + "/"],
}));
execFileSync("swiftc", ["-swift-version", "6", "-parse-as-library", "-package-name", "DrawbridgeTest",
  ...["Origin", "Protocol", "Trust"].map(f => "Sources/DrawbridgeCore/" + f + ".swift"),
  "Tests/Browser/Fixture.swift", "-o", host]);

const child = spawn(chrome, [
  "--headless", "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
  "--disable-sync", "--disable-component-update", "--use-mock-keychain", "--disable-default-apps",
  "--host-resolver-rules=MAP * ~NOTFOUND", "--user-data-dir=" + profile,
  "--remote-debugging-pipe", "--enable-unsafe-extension-debugging", "about:blank",
], { stdio: ["ignore", "ignore", process.env.DEBUG ? "inherit" : "ignore", "pipe", "pipe"] });
const exited = once(child, "exit");
// Bound each test operation independently of the extension's credential lifetime.
const stepTimeout = 15_000;
let nextId = 0;
let pending = "";
let body = "";
const calls = new Map();
const inspectedFrames = new Set();
function send(method, params = {}, sessionId) {
  return new Promise((resolve, reject) => {
    const id = ++nextId;
    const timer = setTimeout(() => reject(Error("Chrome timeout: " + method)), stepTimeout);
    calls.set(id, message => {
      clearTimeout(timer);
      if (message.error) reject(Error(method + " " + message.error.message));
      else resolve(message.result);
    });
    child.stdio[3].write(JSON.stringify({ method, params, sessionId, id }) + "\0");
  });
}
child.stdio[4].setEncoding("utf8");
child.stdio[4].on("data", chunk => {
  const messages = (pending + chunk).split("\0");
  pending = messages.pop();
  for (const item of messages) {
    const { method, params, id, sessionId, result, error } = JSON.parse(item);
    if (id) {
      calls.get(id)?.({ result, error });
      calls.delete(id);
    } else if (method === "Runtime.executionContextCreated") {
      const { origin, auxData } = params.context;
      if (origin === extensionOrigin && auxData?.type === "isolated") {
        inspectedFrames.add(auxData.frameId);
      }
    } else if (method === "Fetch.requestPaused") {
      send("Fetch.fulfillRequest", {
        requestId: params.requestId, responseCode: 200,
        responseHeaders: [{ name: "Content-Type", value: "text/html; charset=utf-8" }],
        body: Buffer.from(body).toString("base64"),
      }, sessionId).catch(() => {});
    }
  }
});
async function eventually(predicate, reason) {
  const deadline = performance.now() + stepTimeout;
  while (performance.now() < deadline) {
    const result = await predicate();
    if (result) return result;
    await delay(20);
  }
  throw Error(reason);
}

async function findTarget(type, url) {
  return eventually(async () => {
    const { targetInfos } = await send("Target.getTargets", { filter: [{ type }] });
    return targetInfos.find(t => t.url === url);
  }, `No ${type} for ${url}`);
}

try {
  const { targetId } = await findTarget("page", "about:blank");
  const { sessionId } = await send("Target.attachToTarget", { targetId, flatten: true });
  const page = (method, params) => send(method, params, sessionId);
  const evaluate = async (expression, session = sessionId) => {
    const response = await send("Runtime.evaluate", {
      expression, returnByValue: true, awaitPromise: true,
    }, session);
    assert(!response.exceptionDetails, response.exceptionDetails?.text);
    return response.result.value;
  };
  await page("Runtime.enable");
  await page("Fetch.enable", { patterns: [{ urlPattern: "*" }] });
  const extension = await send("Extensions.loadUnpacked", { path: resolve("Extension") });
  assert.equal(extension.id, id);
  // loadUnpacked can return before Chrome registers the action listener. A click
  // sent during startup can be lost, and retrying it would test a second invocation.
  const worker = await findTarget("service_worker", extensionOrigin + "/background.js");
  const debug = await send("Target.attachToTarget", { targetId: worker.targetId, flatten: true });
  const inWorker = expression => evaluate(expression, debug.sessionId);
  await eventually(() => inWorker("globalThis.chrome?.action?.onClicked?.hasListeners()"),
    "Drawbridge did not register its action listener");
  const lastFocused = () => inWorker("chrome.windows.getLastFocused()");
  let counter = 0;
  const pair = '<input name="user" autocomplete="username"><input type="password">';
  async function load(content = pair, origin = "https://login.example.test") {
    const url = origin + "/fixture-" + ++counter;
    body = `<!doctype html><form method="post">${content}</form>
      <script>window.events = []; for (let event of ["input", "change", "submit"]) {
        document.addEventListener(event, e => { e.preventDefault(); events.push(e.type) });
      }</script>`;
    inspectedFrames.clear();
    const { frameId } = await page("Page.navigate", { url });
    await eventually(() => evaluate(
      `location.href === "${url}" && document.readyState === "complete" && !!window.events`
    ), "Page did not finish loading " + url);
    for (const type of ["mousePressed", "mouseReleased"]) {
      await page("Input.dispatchMouseEvent", { type, x: 25, y: 15, button: "left", clickCount: 1 });
    }
    await eventually(async () => await evaluate("document.hasFocus()") && (await lastFocused()).focused,
      "Test page or window is unfocused");
    return frameId;
  }
  const values = () => evaluate("Array.from(document.querySelectorAll('input'), f => f.value)");
  await load();
  const tab = await findTarget("tab", await evaluate("location.href"));
  const click = () => send("Extensions.triggerAction", { id, targetId: tab.targetId });
  async function request(scenario) {
    await click();
    await eventually(() => existsSync(launch), "Native fixture did not launch for " + scenario);
    await eventually(() => existsSync(marker), "Native fixture did not validate request for " + scenario);
  }
  async function respond(scenario, command) {
    // Publish the whole command at once. Only the fixture removes it, so a host
    // that exits during a window switch cannot masquerade as a rejected fill.
    writeFileSync(release + ".tmp", command);
    renameSync(release + ".tmp", release);
    await eventually(() => !existsSync(release), "Native fixture did not accept " + scenario);
    await eventually(() => inWorker("!busy"), "Extension still waiting for " + scenario);
    for (const file of [marker, launch]) rmSync(file);
  }
  // Observe the idle page with the worker already listening.
  await delay(250);
  assert.equal(inspectedFrames.size, 0, "Page visit injected an extension script");
  assert.equal(await inWorker("busy"), false, "Page visit started a fill");
  assert(!existsSync(launch), "Page visit ran native messaging");
  await request("first fill");
  const caller = readFileSync(marker, "utf8");
  if (!process.env.CHROME_BIN) assert.equal(caller, "chrome");
  const started = performance.now();
  await respond("first fill", "send");
  const elapsed = Math.round(performance.now() - started);
  assert.deepEqual(await values(), ["dev@example.test", "fixture-only!"],
    `First fill failed after ${elapsed} ms from fixture release to worker completion`);
  assert.deepEqual(await evaluate("events"), ["input", "change", "input", "change"]);
  console.log("PASS action-only Chrome → native framing → isolated top-frame fill (" + caller + ")");

  const denied = [
    ["cancel", null, "cancel"],
    ["expired in transit", null, "expire"],
    ["same-origin navigation", () => load()],
    ["cross-origin navigation", () => load(pair, "https://other.example.test")],
    ["field hidden", () => evaluate("document.querySelector('input').hidden = true")],
    ["field disabled", () => evaluate("document.querySelector('input').disabled = true")],
    ["conflicting username", () => evaluate("document.querySelector('input').value = 'other'")],
    ["cross-site action", () => evaluate("document.forms[0].action = 'https://other.example.test'")],
    ["inactive tab", async () => {
      const next = await send("Target.createTarget", { url: "about:blank" });
      await eventually(() => evaluate("document.hidden"), "Second tab did not activate");
      return next.targetId;
    }],
    ["unfocused window", async () => {
      const initial = await lastFocused();
      const next = await send("Target.createTarget", { url: "about:blank", newWindow: true });
      await send("Target.activateTarget", { targetId: next.targetId });
      await eventually(async () => (await lastFocused()).id !== initial.id, "Window did not change");
      return next.targetId;
    }],
  ];
  for (const [name, action, command = "send"] of denied) {
    await load();
    await request(name);
    const other = await action?.();
    await respond(name, command);
    assert.deepEqual(await evaluate("events"), [], name);
    assert.deepEqual(await values(), [name === "conflicting username" ? "other" : "", ""], name);
    if (name === "inactive tab" || name === "unfocused window") {
      await send("Target.closeTarget", { targetId: other });
      await page("Page.bringToFront");
    }
    console.log("PASS discard after " + name);
  }

  const blocked = [
    ["iframe only", '<iframe srcdoc="<input name=user><input type=password>"></iframe>'],
    ["hidden", '<div hidden>' + pair + '</div>'],
    ["transparent", '<div style="opacity:0">' + pair + '</div>'],
    ["inert", '<div inert>' + pair + '</div>'],
    ["disabled fieldset", '<fieldset disabled>' + pair + '</fieldset>'],
    ["offscreen", '<div style="transform:translateX(100vw)">' + pair + '</div>'],
    ["occluded", pair + '<div style="position:fixed;inset:0"></div>'],
    ["readonly", pair.replace("<input ", "<input readonly ")],
    ["new password", pair.replace('type="password"', 'type="password" autocomplete="new-password"')],
    ["multiple password fields", pair + '<input type="password">'],
    ["ambiguous usernames", '<input autocomplete="username">' + pair],
    ["unrelated input", '<input name="query"><input type="password">'],
    ["cross-origin submit", pair + '<button formaction="https://other.example.test">Go</button>'],
  ];
  for (const [name, html] of blocked) {
    const frame = await load(html);
    assert.equal(inspectedFrames.size, 0, "Passive injection for " + name);
    await click();
    // The isolated world is created on first inspection of this document.
    // Its creation remains observable even after the toolbar badge clears.
    await eventually(async () => existsSync(launch) ||
      (inspectedFrames.has(frame) && await inWorker("!busy")),
      "No completed top-level inspection for " + name);
    assert(!existsSync(launch), "Host launched for " + name);
    assert.equal(inspectedFrames.size, 1, "Inspected a subframe for " + name);
    assert.deepEqual(await evaluate("events"), [], name);
    console.log("PASS no vault request for " + name);
  }
} finally {
  if (child.exitCode == null) await send("Browser.close").catch(() => child.kill());
  await exited;
  rmSync(root, { recursive: true, force: true, maxRetries: 3 });
}
