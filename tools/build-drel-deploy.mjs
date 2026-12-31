// The Pages Function imports this snapshot. It never fetches code from a
// branch or accepts Worker scripts, origins or bindings from the browser.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync, copyFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const project = new URL("../infra/cloudflare/drel-private/", import.meta.url);
const build = new URL("../build/drel-deploy/", import.meta.url);
mkdirSync(build, { recursive: true });
for (const file of ["package.json", "package-lock.json"]) {
  copyFileSync(new URL(file, project), new URL(file, build));
}
const qrPath = "node_modules/qrcode-generator/dist/qrcode.js";
// Pin the exact bytes of the QR renderer that will run on the OAuth callback.
const digest = "79ec86f82856005b1c887905cfccfcfbec3821ca61c7fd5a952faa5f778f791c";
function readQR(dir) {
  try {
    const bytes = readFileSync(new URL(qrPath, dir));
    if (createHash("sha256").update(bytes).digest("hex") === digest) return bytes.toString();
  } catch { /* Not installed yet. */ }
}
let qr = readQR(project) ?? readQR(build);
if (!qr) {
  execFileSync("npm", ["ci", "--ignore-scripts", "--omit=dev", "--no-fund", "--no-audit"],
    { cwd: fileURLToPath(build), stdio: "inherit" });
  qr = readQR(build);
}
if (!qr) throw new Error("Review the new QR library before changing its pinned digest.");
const config = JSON.parse(readFileSync(new URL("wrangler.jsonc", project)));
const modules = {};
for (const name of ["index.js", "apps.js", "mcp.js", "sample.js", "pair.js", "envelope.js", "apns.js", "content.js"]) {
  modules[name] = readFileSync(new URL("src/" + name, project), "utf8");
}
modules["bootstrap.js"] = readFileSync(new URL("../infra/cloudflare/drel-deploy/bootstrap.js", import.meta.url), "utf8");
// The animated "where it goes" figure the pairing page shows (the same two
// files the site's /self-hosted/ page loads): served by the deployed Worker
// itself, so the page never loads anything from drel.app.
const site = new URL("../docs/site/assets/", import.meta.url);
const flow = { js: readFileSync(new URL("flow.js", site), "utf8"), css: readFileSync(new URL("flow.css", site), "utf8") };
writeFileSync(new URL("snapshot.json", build), JSON.stringify({ config, modules, qr, flow }));
