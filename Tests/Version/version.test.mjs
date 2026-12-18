import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import test from "node:test";

const script = resolve("Scripts/version.mjs");

// Run the same commands as Actions, including real commits, in a disposable repository.
function repository(t, initial = "0.1.0", bootstrap = false) {
  const cwd = mkdtempSync(join(tmpdir(), "drawbridge-version-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const env = { PATH: process.env.PATH, HOME: cwd, GIT_CONFIG_NOSYSTEM: "1" };
  const run = (file, ...args) => execFileSync(file, args, {
    cwd, env, encoding: "utf8", stdio: "pipe",
  }).trim();
  const git = (...args) => run("git", ...args);
  const version = (...args) => run(process.execPath, script, ...args);
  const head = () => git("rev-parse", "HEAD");
  const commit = () => {
    git("add", ".");
    git("commit", "--allow-empty", "-qm", "Simulate a merged change");
    return head();
  };
  const manifest = join(cwd, "Extension/manifest.json");
  const set = value => writeFileSync(manifest, JSON.stringify({ manifest_version: 3, version: value }));
  const get = () => JSON.parse(readFileSync(manifest)).version;
  const enable = () => writeFileSync(join(cwd, ".github/workflows/version.yml"), "enabled");
  git("init", "-q", "--object-format=sha256", "--initial-branch=main");
  git("config", "user.name", "Test");
  git("config", "user.email", "test@example.invalid");
  mkdirSync(join(cwd, "Extension"));
  mkdirSync(join(cwd, ".github/workflows"), { recursive: true });
  if (!bootstrap) enable();
  set(initial);
  const base = commit();
  return { base, version, commit, get, set, head, enable };
}

test("install versioning at 0.1.0 and count the next multi-commit PR once", t => {
  const r = repository(t, "1.0.0", true);
  r.enable();
  r.set("0.1.0");
  r.version("check", r.base);
  const start = r.commit();
  r.version("merge", r.base, start);
  assert.equal(r.head(), start);
  r.commit();
  const merged = r.commit();
  r.version("merge", start, merged);
  assert.equal(r.get(), "0.1.1");
  const recorded = r.head();
  r.version("merge", start, merged);
  assert.equal(r.head(), recorded);
});

test("two PRs merged before either job runs can finish in either order", t => {
  const r = repository(t, "0.1.9");
  const first = r.commit();
  const second = r.commit();
  r.version("merge", first, second);
  assert.equal(r.get(), "0.1.10");
  r.version("merge", r.base, first);
  assert.equal(r.get(), "0.1.11");
  r.version("merge", first, second);
  assert.equal(r.get(), "0.1.11");
});

test("manual bumps start at patch zero and supersede delayed older events", t => {
  const r = repository(t, "0.1.7");
  const late = r.commit();
  for (const [command, expected] of [["bump-minor", "0.2.0"], ["bump-major", "1.0.0"]]) {
    const base = r.head();
    r.version(command);
    r.version("check", base);
    const merged = r.commit();
    r.version("merge", base, merged);
    r.version("merge", r.base, late);
    assert.equal(r.head(), merged);
    assert.equal(r.get(), expected);
    r.version("merge", merged, r.commit());
    assert.equal(r.get(), expected.slice(0, -1) + "1");
  }
});

test("reject patch edits, downgrades, invalid components and silent overflow", t => {
  const r = repository(t, "1.2.3");
  for (const invalid of ["1.2.4", "1.2.0", "0.3.0", "1.1.0", "1.3.1", "1.3", "1.03.0",
                         "1.3.0-rc", "0.0.0", "1.65536.0", "1.3.0.1", null, 2]) {
    r.set(invalid);
    assert.throws(() => r.version("check", r.base), /Leave the patch|Expected a nonzero/);
  }
  r.set("1.2.65535");
  const limit = r.commit();
  assert.throws(() => r.version("check", limit), /Patch limit/);
  r.version("bump-minor");
  r.version("check", limit);
  assert.equal(r.get(), "1.3.0");
});
