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
// --check     validate the source only
// --out       output path (default docs/site/skills.json)
// --site-root directory that holds skills/<id>/<file> for sha256 (default build/drel-site-staging)
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const option = (name) => {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : undefined;
};
const SOURCE = resolve(ROOT, "docs/site/skills/index.json");
const OUT = resolve(ROOT, option("--out") ?? "docs/site/skills.json");
const SITE_ROOT = resolve(ROOT, option("--site-root") ?? "build/drel-site-staging");
const CHECK_ONLY = args.includes("--check");

const SEMVER = /^\d+\.\d+\.\d+$/;
const ID = /^[a-z0-9-]+$/;

export function validateSkills(document) {
  const errors = [];
  const skills = document?.skills;
  if (!Array.isArray(skills) || skills.length === 0) errors.push("skills must be a non-empty array");
  const seen = new Set();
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
  }
  return errors;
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

const document = JSON.parse(readFileSync(SOURCE, "utf8"));
const errors = validateSkills(document);
if (errors.length) {
  console.error("skills/index.json is invalid:\n" + errors.map((error) => `- ${error}`).join("\n"));
  process.exit(1);
}
if (CHECK_ONLY) {
  console.log(`skills/index.json ok (${document.skills.length} skills)`);
  process.exit(0);
}

const skills = document.skills.map((skill) => {
  const entry = { ...skill };
  if (typeof skill.downloadUrl === "string" && skill.downloadUrl.startsWith("https://drel.app/skills/")) {
    const local = resolve(SITE_ROOT, skill.downloadUrl.slice("https://drel.app/".length));
    if (existsSync(local)) {
      entry.bytes = readFileSync(local).length;
      entry.sha256 = createHash("sha256").update(readFileSync(local)).digest("hex");
    }
  }
  return entry;
});

const output = { generatedAt: new Date().toISOString(), skills };
writeFileSync(OUT, JSON.stringify(output, null, 2) + "\n");
console.log(`wrote ${OUT} (${skills.length} skills, ${skills.filter((skill) => skill.sha256).length} with sha256)`);
