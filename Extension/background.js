"use strict";

const HOST = "io.github.ttulttul.drawbridge";
let busy = false;

// Chrome copies this function into an isolated world. No listener, globals, or DOM markers
// survive the call. Preflight returns only a boolean and never sends form data to the host.
function loginForm(origin, credential) {
  function current() {
    return window === window.top && window.isSecureContext && window.origin === origin &&
      location.protocol === "https:" && location.origin === origin &&
      document.visibilityState === "visible" && document.hasFocus() &&
      !document.activeElement?.matches("iframe, frame");
  }

  function editable(field) {
    if (!field.isConnected || field.ownerDocument !== document || field.readOnly ||
        field.matches(":disabled") ||
        field.closest('[hidden], [inert], [aria-hidden="true"], [aria-disabled="true"]') ||
        !field.checkVisibility({
          opacityProperty: true, visibilityProperty: true, contentVisibilityAuto: true,
        })) return false;
    for (let node = field; node; node = node.parentElement) {
      const style = getComputedStyle(node);
      if (+style.opacity < 0.5 || style.filter !== "none") return false;
    }
    const box = field.getBoundingClientRect();
    const x = box.left + box.width / 2;
    const y = box.top + box.height / 2;
    return box.width >= 32 && box.height >= 12 && x >= 0 && x < innerWidth &&
      y >= 0 && y < innerHeight && document.elementFromPoint(x, y) === field;
  }

  if (!current()) return false;
  const fields = Array.from(document.querySelectorAll("input"));
  const passwords = fields.filter(f => f.type === "password");
  if (passwords.length !== 1) return false;
  const password = passwords[0];
  const form = password.form;
  const purpose = f => f.autocomplete.toLowerCase().split(/\s+/);
  if (!editable(password) || password.value ||
      purpose(password).some(p => !["", "on", "off", "current-password", "webauthn"].includes(p))) {
    return false;
  }

  // A form can override its action on an individual submit button.
  if (form) {
    const sameOrigin = action => !action ||
      httpsOriginOfAction(new URL(action, document.baseURI)) === origin;
    function httpsOriginOfAction(url) {
      return url.protocol === "https:" && !url.username && !url.password && url.origin;
    }
    if (!sameOrigin(form.getAttribute("action")) ||
        Array.from(document.querySelectorAll("[formaction]")).some(button =>
          button.form === form && !sameOrigin(button.getAttribute("formaction")))) return false;
  }

  const candidates = fields.filter(f =>
    f.form === form && ["text", "email"].includes(f.type) && editable(f) &&
    (f.compareDocumentPosition(password) & Node.DOCUMENT_POSITION_FOLLOWING));
  const explicit = candidates.filter(f => purpose(f).includes("username"));
  const choices = explicit.length ? explicit : candidates.filter(f =>
    purpose(f).every(p => ["", "on", "off", "email", "webauthn"].includes(p)) &&
    (f.type === "email" || purpose(f).includes("email") ||
     /user|e[-_]?mail|login|identifier/i.test(f.name + " " + f.id)));
  if (choices.length !== 1) return false;
  const username = choices[0];
  if (!credential) return true;

  const fits = (field, value) => field.maxLength < 0 || field.maxLength >= value.length;
  if ((username.value && username.value !== credential.username) ||
      !fits(username, credential.username) || !fits(password, credential.password)) return false;
  const now = Date.now();
  if (!current() || now < credential.issuedAtMs || now >= credential.issuedAtMs + 3000 ||
      performance.timeOrigin + performance.now() >= credential.issuedAtMs + 3000) return false;

  // Write both values synchronously before page event handlers can replace either field.
  const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
  set.call(username, credential.username);
  set.call(password, credential.password);
  for (const field of [username, password]) {
    field.dispatchEvent(new Event("input", { bubbles: true }));
    field.dispatchEvent(new Event("change", { bubbles: true }));
  }
  return true;
}

function httpsOrigin(url) {
  const parsed = new URL(url);
  if (parsed.protocol !== "https:" || parsed.username || parsed.password) throw Error();
  return parsed.origin;
}

async function foreground(tab, origin) {
  const [live, win] = await Promise.all([chrome.tabs.get(tab.id), chrome.windows.getLastFocused()]);
  if (!live.active || live.windowId !== tab.windowId || win.id !== tab.windowId ||
      live.pendingUrl || httpsOrigin(live.url) !== origin) throw Error();
  return win.focused;
}

async function inspect(tab, origin, documentId, credential) {
  const target = documentId ? { tabId: tab.id, documentIds: [documentId] }
                            : { tabId: tab.id, frameIds: [0] };
  const results = await chrome.scripting.executeScript({
    target, world: "ISOLATED", injectImmediately: true, func: loginForm,
    args: [origin, credential ?? null],
  });
  const [reply] = results;
  if (results.length !== 1 || reply.frameId !== 0 || !reply.documentId || reply.result !== true ||
      (documentId && reply.documentId !== documentId)) throw Error();
  return reply.documentId;
}

// One port per action keeps the MV3 worker alive while the native window has focus.
function requestOnce(request) {
  return new Promise((resolve, reject) => {
    const port = chrome.runtime.connectNative(HOST);
    let done = false;
    const timeout = setTimeout(() => finish(), 125000);
    function finish(reply) {
      if (done) return;
      done = true;
      clearTimeout(timeout);
      port.disconnect();
      if (reply === undefined) reject(Error());
      else resolve(reply);
    }
    port.onDisconnect.addListener(() => {
      void chrome.runtime.lastError;
      finish();
    });
    port.onMessage.addListener(finish);
    try { port.postMessage(request); } catch { finish(); }
  });
}

function valid(reply, request) {
  const now = Date.now();
  const text = (value, max) => typeof value === "string" && value.length > 0 &&
    value.length <= max && !/[\0\r\n]/.test(value);
  return reply?.requestId === request.requestId && reply.documentId === request.documentId &&
    reply.origin === request.origin && reply.expiresInSeconds === 3 &&
    Number.isSafeInteger(reply.issuedAtMs) && now >= reply.issuedAtMs &&
    now < reply.issuedAtMs + 3000 && text(reply.username, 1024) && text(reply.password, 8192);
}

async function fill(tab) {
  if (!tab?.active || !Number.isInteger(tab.id) || tab.pendingUrl) throw Error();
  const origin = httpsOrigin(tab.url);
  const [documentId, focused] = await Promise.all([inspect(tab, origin), foreground(tab, origin)]);
  if (!focused) throw Error();
  const request = { operation: "requestFill", origin, requestId: crypto.randomUUID(), documentId };
  const reply = await requestOnce(request);
  if (!valid(reply, request)) return;

  // Drop our references even if a renderer stalls during the second inspection.
  const discard = () => { reply.username = reply.password = ""; };
  const expiry = setTimeout(discard, reply.issuedAtMs + 3000 - Date.now());
  try {
    // Give macOS one short handoff after the panel closes. Never activate a tab or window.
    if (!await foreground(tab, origin)) {
      await new Promise(resolve => setTimeout(resolve, 150));
      if (!await foreground(tab, origin)) return;
    }
    if (await inspect(tab, origin) !== documentId) return;
    if (!await foreground(tab, origin) || !valid(reply, request)) return;
    await inspect(tab, origin, documentId, {
      username: reply.username, password: reply.password, issuedAtMs: reply.issuedAtMs,
    });
  } finally {
    clearTimeout(expiry);
    discard();
  }
}

chrome.action.onClicked.addListener(async tab => {
  if (busy) return;
  busy = true;
  try {
    await fill(tab);
  } catch {
    // No logging or error payloads. Feedback stays on the toolbar, outside the page.
    const tabId = tab.id;
    chrome.action.setBadgeText({ tabId, text: "!" }).catch(() => {});
    setTimeout(() => chrome.action.setBadgeText({ tabId, text: "" }).catch(() => {}), 2500);
  } finally {
    busy = false;
  }
});
