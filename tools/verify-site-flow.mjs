#!/usr/bin/env node
// Behaviour check for the「数据怎么流」player (docs/site/assets/flow.js) on a
// page that carries it, in a real browser:
//
//   python3 tools/serve-drel-site.py --dir docs/site --host 0.0.0.0 --port 8811
//   node tools/verify-site-flow.mjs http://192.168.0.4:8811/self-hosted/
//   node tools/verify-site-flow.mjs https://drel.app/self-hosted/ 1280
//
// The story tabs are a tablist and the highlight is drawn by `aria-selected`
// (flow.css), so once a tab is chosen it, and only it, must carry that — the
// player once changed the story and left the highlight on the first tab. The
// check chooses every story in turn, returns to the first and expects its
// stations back, and flips the page's language with a story chosen.
//
// It runs in the cloud browser (tools/cloud-browser.mjs), so the page has to
// be reachable from there: a preview on this Mac listens on 0.0.0.0 and the
// URL uses the LAN address. `BROWSER=local` runs it in a browser on the
// machine itself (a CI runner, with CHROME_PATH set) — not on the development
// Mac, which must not start Chrome. Screenshots go to SHOT_DIR (default
// `verify/`). What it reads is the DOM and the computed styles; how the
// figure looks is for the screenshots.
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { launch } from './cloud-browser.mjs';

const url = process.argv[2];
if (!url) {
  console.error('usage: node tools/verify-site-flow.mjs <page url> [viewport width]');
  process.exit(2);
}
const width = Number(process.argv[3] || 430);
const PLAYER = '.flow[data-flow]';
const TABS = `${PLAYER} .stories button`;
const page = await launch({
  width, height: 900,
  ...(process.env.BROWSER === 'local' ? { profile: mkdtempSync(join(tmpdir(), 'drel-flow-')) } : {})
});
let passed = 0, failed = 0;
const check = (ok, what, detail = '') => {
  ok ? passed++ : failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'}: ${what}${detail ? ` — ${detail}` : ''}`);
};
const info = what => console.log(`INFO: ${what}`);

const read = () => page.ev(`(() => [...document.querySelectorAll(${JSON.stringify(TABS)})].map(b => ({
  text: b.textContent.trim(), selected: b.getAttribute('aria-selected'), background: getComputedStyle(b).backgroundColor
})))()`);
const stations = () => page.ev(
  `[...document.querySelectorAll(${JSON.stringify(`${PLAYER} .flow-track .station .name`)})].map(n => n.textContent.trim()).join(' | ')`);
// The tabs that carry aria-selected, and the tabs whose background is painted
// (an unselected tab's `background: none` computes to fully transparent).
const selected = tabs => tabs.flatMap((t, i) => t.selected === 'true' ? [i] : []);
const alpha = background => {
  const match = /^rgba?\(([^)]+)\)$/.exec(background), parts = match ? match[1].split(/[,\s/]+/).filter(Boolean) : [];
  return !match ? 1 : parts.length === 4 ? Number(parts[3]) : 1;
};
const painted = tabs => tabs.flatMap((t, i) => alpha(t.background) > 0 ? [i] : []);
const described = tabs => `aria-selected=[${tabs.map(t => t.selected).join(', ')}], background=[${tabs.map(t => t.background).join(', ')}]`;
const choose = async k => {
  await page.ev(`document.querySelector(${JSON.stringify(PLAYER)}).scrollIntoView({ block: 'center' })`);
  await page.sleep(300);
  await page.clickNth(TABS, k);
  await page.sleep(600);
};

try {
  await page.goto(url);
  const mounted = await page.waitFor(`!!document.querySelector(${JSON.stringify(`${PLAYER} .play`)})`, 20000);
  check(mounted, 'the player mounted on the page');
  if (mounted) {
    await page.ev(`document.querySelector(${JSON.stringify(PLAYER)}).scrollIntoView({ block: 'center' })`);
    await page.sleep(400);
    const first = await read();
    check(first.length >= 2, 'the player offers at least two stories', first.map(t => t.text).join(' / '));
    check(selected(first).join() === '0', 'on load the first story is the selected tab', described(first));
    check(painted(first).join() === '0', 'on load the highlight is drawn on the first tab', described(first));
    const firstStations = await stations();
    await page.shot(`flow-${width}-story-0`);
    for (let k = 1; k < first.length; k++) {
      await choose(k);
      const tabs = await read();
      check(selected(tabs).join() === String(k), `「${tabs[k].text}」chosen: only that tab is selected`, described(tabs));
      check(painted(tabs).join() === String(k), `「${tabs[k].text}」chosen: the highlight is drawn on it`, described(tabs));
      info(`the stage reads: ${await stations()}`);
      await page.shot(`flow-${width}-story-${k}`);
    }
    await choose(0);
    const back = await read();
    check(selected(back).join() === '0', 'back on the first story: only that tab is selected', described(back));
    check(painted(back).join() === '0', 'back on the first story: the highlight is drawn on it', described(back));
    const backStations = await stations();
    check(backStations === firstStations, 'back on the first story: its stations are shown again', backStations);
    // The page's language toggle changes the lang of the nearest [lang] ancestor.
    const flip = () => page.ev(`(() => {
      const owner = document.querySelector(${JSON.stringify(PLAYER)}).closest('[lang]') || document.documentElement;
      const zh = (owner.getAttribute('lang') || '').toLowerCase().startsWith('zh');
      owner.setAttribute('lang', zh ? 'en' : 'zh-CN');
      return zh ? 'en' : 'zh-CN';
    })()`);
    await choose(first.length - 1);
    const before = await read();
    const lang = await flip();
    await page.sleep(800);
    const after = await read();
    check(selected(after).join() === String(first.length - 1), `the page switched to ${lang}: the chosen story stays selected`, described(after));
    check(after.map(t => t.text).join() !== before.map(t => t.text).join(), `the page switched to ${lang}: the tab names follow`, after.map(t => t.text).join(' / '));
    await flip();
    await page.sleep(800);
    check(selected(await read()).join() === String(first.length - 1), 'the page switched back: the chosen story stays selected');
  }
} finally {
  await page.close();
}
check(page.errors.length === 0, 'no page errors were logged', page.errors.join(' ; '));
console.log(`Summary: ${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
