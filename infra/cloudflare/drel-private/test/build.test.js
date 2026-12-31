import assert from "node:assert/strict";
import { test } from "node:test";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, rmSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

// wrangler runs build.command with the template directory as the working
// directory. From `infra/cloudflare/drel-private` the site's assets are
// three levels up: on 2026-12-31 (#198) the command said two, and every
// `wrangler dev` and `wrangler deploy` of the template failed at the copy.
const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const cfg = JSON.parse(readFileSync(resolve(root, "wrangler.jsonc"), "utf8"));

test("the wrangler build runs from the template directory and brings in the figure's script and stylesheet", () => {
  rmSync(resolve(root, "public"), { recursive: true, force: true });
  execFileSync("sh", ["-c", cfg.build.command], { cwd: root, stdio: "pipe" });
  const site = resolve(root, "..", "..", "..", "docs", "site", "assets");
  for (const name of ["flow.js", "flow.css"]) {
    assert.ok(existsSync(resolve(root, "public", name)), `public/${name} is missing after the build`);
    assert.deepEqual(readFileSync(resolve(root, "public", name)), readFileSync(resolve(site, name)), `public/${name} differs from the site's`);
  }
  assert.ok(existsSync(resolve(root, "public", "qr.js")), "public/qr.js is missing after the build");
});
