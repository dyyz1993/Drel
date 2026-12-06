#!/usr/bin/env node
// Generates https://drel.app/skills.json from docs/site/skills/index.json.
//
// drel.app is a Cloudflare Pages project (direct upload, no Functions), so the
// skill index is a static file: clients fetch /skills.json and apply
// `?v=<sdkVersion>` themselves (keep skills whose sdkVersion <= v; `latest`
// keeps everything). Page routes such as /skills/<id>/ stay on Pages.
//
// Usage:
//   node tools/build-drel-skills-index.mjs [--check] [--out <file>] [--site-root <dir>]
// --check     validate the source and confirm the committed index is current
// --out       output path (default docs/site/skills.json)
// --site-root directory that holds skills/<id>/<file> for sha256 (default build/drel-site-staging)
//
// The index also publishes the SDK Lab's preconditions:
// `interfaces` lists every lab interface with its preconditions, copied from
// docs/site/lab/v1/preconditions.json (generated from the Swift table by
// tools/build-drel-lab-preconditions.py), and a skill that documents one
// interface repeats that interface's list as its own `preconditions`.
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const MIRROR = resolve(ROOT, "docs/site/lab/v1/preconditions.json");
const args = process.argv.slice(2);
const option = (name) => {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : undefined;
};
const SOURCE = resolve(ROOT, "docs/site/skills/index.json");
const OUT = resolve(ROOT, option("--out") ?? "docs/site/skills.json");
const SITE_ROOT = resolve(ROOT, option("--site-root") ?? "build/drel-site-staging");
const CHECK_ONLY = args.includes("--check");
// `--check --out <file>` validates the source only, the way a staging build
// calls it; without `--out` it also proves the committed copy is current.
const VERIFY_COMMITTED = CHECK_ONLY && !option("--out");

const SEMVER = /^\d+\.\d+\.\d+$/;
const ID = /^[a-z0-9-]+$/;
// Lab interface ids keep their wire casing (`pickImage`, `getLocation`).
const INTERFACE_ID = /^[A-Za-z][A-Za-z0-9-]*$/;
const KINDS = new Set(["systemPermission", "realDevice", "network", "registeredApp", "notificationsEnabled", "userGesture", "hostBuild", "other"]);

export function validatePreconditions(list, where) {
  const errors = [];
  if (!Array.isArray(list)) return [`${where}: preconditions must be an array`];
  list.forEach((row, index) => {
    const at = `${where}.preconditions[${index}]`;
    if (!row || typeof row !== "object") { errors.push(`${at}: must be an object`); return; }
    if (!KINDS.has(row.kind)) errors.push(`${at}: kind must be one of ${[...KINDS].join(", ")}`);
    if (typeof row.title !== "string" || !row.title.trim()) errors.push(`${at}: title is required`);
    if (typeof row.detail !== "string" || !row.detail.trim()) errors.push(`${at}: detail is required`);
    if (row.kind === "systemPermission" && typeof row.value !== "string") errors.push(`${at}: value must name the permission`);
    if (row.kind === "hostBuild" && (typeof row.value !== "string" || !row.value.trim())) errors.push(`${at}: value must name the build`);
  });
  return errors;
}

export function validateSkills(document) {
  const errors = [];
  const skills = document?.skills;
  if (!Array.isArray(skills) || skills.length === 0) errors.push("skills must be a non-empty array");
  const seen = new Set();
  const interfaces = readInterfaces();
  for (const skill of skills ?? []) {
    const where = skill?.id ?? "(missing id)";
    if (typeof skill?.id !== "string" || !ID.test(skill.id)) {
      errors.push(`${where}: id must be lowercase letters, digits and dashes`);
    }
    if (seen.has(skill?.id)) errors.push(`${where}: duplicate id`);
    seen.add(skill?.id);
    for (const field of ["version", "sdkVersion"]) {
      if (typeof skill?.[field] !== "string" || !SEMVER.test(skill[field])) {
        errors.push(`${where}: ${field} must be semver (x.y.z)`);
      }
    }
    for (const field of ["name", "summary", "docUrl", "install"]) {
      if (typeof skill?.[field] !== "string" || !skill[field].trim()) errors.push(`${where}: ${field} is required`);
    }
    if (typeof skill?.docUrl === "string" && !skill.docUrl.startsWith("https://")) errors.push(`${where}: docUrl must be https`);
    if (skill?.downloadUrl != null && !String(skill.downloadUrl).startsWith("https://")) errors.push(`${where}: downloadUrl must be https or null`);
    // `preconditions` is generated, never typed by hand: a skill names the one
    // interface it documents and inherits that interface's list.
    if (skill?.interface != null) {
      if (typeof skill.interface !== "string" || !INTERFACE_ID.test(skill.interface)) {
        errors.push(`${where}: interface must be a catalogue id`);
      } else if (!interfaces.some((item) => item.id === skill.interface)) {
        errors.push(`${where}: interface ${skill.interface} is not in ${MIRROR}`);
      }
    }
    if (skill?.preconditions != null) errors.push(`${where}: preconditions is generated from the interface; remove it`);
  }
  if (!interfaces.length) errors.push(`no interfaces in ${MIRROR}`);
  return errors;
}

// The SDK Lab's preconditions, in catalogue order. A missing or malformed
// mirror is a hard failure: the index must never silently drop the notice.
function readInterfaces() {
  if (!existsSync(MIRROR)) {
    throw new Error(`missing ${MIRROR}; run tools/build-drel-lab-preconditions.py`);
  }
  const mirror = JSON.parse(readFileSync(MIRROR, "utf8"));
  if (mirror.schemaVersion !== 1 || !Array.isArray(mirror.interfaces) || mirror.interfaces.length === 0) {
    throw new Error(`${MIRROR} is not a schemaVersion 1 interface list`);
  }
  const seen = new Set();
  for (const item of mirror.interfaces) {
    if (!item || !INTERFACE_ID.test(item.id ?? "")) throw new Error(`${MIRROR}: interface id is invalid`);
    if (seen.has(item.id)) throw new Error(`${MIRROR}: interface ${item.id} is listed twice`);
    seen.add(item.id);
    const problems = validatePreconditions(item.preconditions, item.id);
    if (problems.length) throw new Error(`${MIRROR}: ${problems.join("; ")}`);
  }
  return mirror.interfaces;
}

function compareVersions(left, right) {
  const a = left.split(".").map(Number);
  const b = right.split(".").map(Number);
  for (let index = 0; index < 3; index += 1) {
    if (a[index] !== b[index]) return a[index] - b[index];
  }
  return 0;
}

// The filter the app applies client-side; exported so the app docs and tests
// can point at one definition.
export function filterSkills(skills, requested) {
  const version = typeof requested === "string" && requested.trim() && requested.trim() !== "latest" ? requested.trim().replace(/^v/, "") : null;
  if (!version || !SEMVER.test(version)) return skills.slice();
  return skills.filter((skill) => compareVersions(skill.sdkVersion, version) <= 0);
}

let document;
try {
  document = JSON.parse(readFileSync(SOURCE, "utf8"));
  const errors = validateSkills(document);
  if (errors.length) {
    console.error("skills/index.json is invalid:\n" + errors.map((error) => `- ${error}`).join("\n"));
    process.exit(1);
  }
} catch (error) {
  console.error(`skills/index.json cannot be used: ${error.message}`);
  process.exit(1);
}

const interfaces = readInterfaces();
const skills = document.skills.map((skill) => {
  const entry = { ...skill };
  if (typeof skill.interface === "string") {
    const target = interfaces.find((item) => item.id === skill.interface);
    entry.preconditions = target.preconditions;
  }
  if (typeof skill.downloadUrl === "string" && skill.downloadUrl.startsWith("https://drel.app/skills/")) {
    const local = resolve(SITE_ROOT, skill.downloadUrl.slice("https://drel.app/".length));
    if (existsSync(local)) {
      entry.bytes = readFileSync(local).length;
      entry.sha256 = createHash("sha256").update(readFileSync(local)).digest("hex");
    }
  }
  return entry;
});

const output = { generatedAt: new Date().toISOString(), skills, interfaces };
const text = JSON.stringify(output, null, 2) + "\n";

if (CHECK_ONLY) {
  if (VERIFY_COMMITTED) {
    const committed = JSON.parse(readFileSync(OUT, "utf8"));
    const current = JSON.parse(text);
    delete committed.generatedAt;
    delete current.generatedAt;
    // Digests are computed from the staging tree, which exists only after a
    // site build; they are not part of what "current" means here.
    for (const skill of [...committed.skills, ...current.skills]) {
      delete skill.bytes;
      delete skill.sha256;
    }
    if (JSON.stringify(committed) !== JSON.stringify(current)) {
      console.error(`${OUT} is stale; run: node ${fileURLToPath(import.meta.url)}`);
      process.exit(1);
    }
    console.log(`skills/index.json ok (${skills.length} skills, ${interfaces.length} interfaces); ${OUT} is current`);
    process.exit(0);
  }
  console.log(`skills/index.json ok (${skills.length} skills, ${interfaces.length} interfaces)`);
  process.exit(0);
}

writeFileSync(OUT, text);
console.log(`wrote ${OUT} (${skills.length} skills, ${skills.filter((skill) => skill.sha256).length} with sha256, ${interfaces.length} interfaces)`);
