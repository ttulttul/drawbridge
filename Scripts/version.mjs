// Keep one version in the source tree. The macOS package reads this same manifest.
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";

const manifest = "Extension/manifest.json";
const source = readFileSync(manifest, "utf8");
const git = (...args) => execFileSync("git", args, { encoding: "utf8" }).trim();

function parse(text) {
  const { version } = JSON.parse(text);
  const parts = typeof version === "string" ? version.split(".") : [];
  if (parts.length !== 3 || version === "0.0.0" ||
      parts.some(n => !/^(0|[1-9][0-9]{0,4})$/.test(n) || Number(n) > 65535)) {
    throw Error("Expected a nonzero major.minor.patch with each component in 0…65535");
  }
  return parts.map(Number);
}

function commitID(sha) {
  if (!/^(?:[0-9a-f]{40}|[0-9a-f]{64})$/.test(sha)) throw Error("Expected a full Git commit ID");
  return sha;
}

function versionAt(sha) {
  return parse(git("show", commitID(sha) + ":" + manifest));
}

function update(parts) {
  const version = parts.join(".");
  const updated = source.replace(/("version"\s*:\s*)"[^"]*"/, '$1"' + version + '"');
  if (parse(updated).join(".") !== version) throw Error("Cannot update manifest version");
  writeFileSync(manifest, updated);
  console.log("Drawbridge " + version);
  return version;
}

// Return true only when a merge should take the next patch.
function needsPatch(base, proposed) {
  if (!git("ls-tree", "--name-only", commitID(base), "--", ".github/workflows/version.yml")) {
    // The initial PR replaces the old 1.0.0 placeholder.
    if (proposed.join(".") !== "0.1.0") throw Error("Start Drawbridge at 0.1.0");
    return false;
  }
  const [major, minor, patch] = versionAt(base);
  const [nextMajor, nextMinor, nextPatch] = proposed;
  if (nextMajor === major && nextMinor === minor && nextPatch === patch) {
    if (patch === 65535) throw Error("Patch limit reached. Bump the major or minor version.");
    return true;
  }
  const newer = nextMajor > major || (nextMajor === major && nextMinor > minor);
  if (newer && nextPatch === 0) return false;
  throw Error("Leave the patch to Actions. Use make bump-minor or make bump-major.");
}

const [command, base, merge] = process.argv.slice(2);
const current = parse(source);
const [major, minor, patch] = current;

function recordMerge() {
  git("merge-base", "--is-ancestor", commitID(base), commitID(merge));
  git("merge-base", "--is-ancestor", merge, "HEAD");
  const proposed = versionAt(merge);
  const marker = "Drawbridge-Merge: " + merge;
  if (!needsPatch(base, proposed)) return console.log("Version set by the merged PR");
  if (git("log", "--first-parent", "-1", "--format=%H", "--grep=^" + marker + "$",
          merge + "..HEAD", "--", manifest)) return console.log("Merge already counted");

  // Other PRs can land before this job runs. Count from the latest patch, but
  // never carry a delayed event across a subsequent major or minor bump.
  if (major !== proposed[0] || minor !== proposed[1]) return console.log("Newer series on main");
  const version = update([major, minor, patch + 1]);
  git("commit", "-m", "Bump Drawbridge to " + version, "-m", marker, "--", manifest);
}

switch (command) {
  case "check":
    if (base !== undefined) needsPatch(base, current);
    console.log("Drawbridge " + current.join("."));
    break;
  case "bump-major": update([major + 1, 0, 0]); break;
  case "bump-minor": update([major, minor + 1, 0]); break;
  case "merge": recordMerge(); break;
  default: throw Error("Expected check, bump-major, bump-minor or merge");
}
