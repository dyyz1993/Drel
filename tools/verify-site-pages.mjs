#!/usr/bin/env node
// Browser check for the reference pages on the built site: the Bridge API
// reference, the offline packages reference, the self-hosted guide and the
// docs index pages. Every page must mount its interactive view without a
// load error or a console error, must not overflow the viewport at phone and
// desktop widths, the Bridge search must narrow its catalog, and the
// language toggle must translate the stored-content guide.
//
//   python3 tools/serve-drel-site.py --port 8788 &
//   BROWSER=local CHROME_PATH=... SHOT_DIR=verify node tools/verify-site-pages.mjs http://127.0.0.1:8788
//
// It runs where verify-site-flow.mjs runs (the cloud browser, or BROWSER=local
// on a CI runner). Titles are translated, so searches are compared by count.
import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { launch } from './cloud-browser.mjs';

const base = (process.argv[2] || '').replace(/\/$/, '');
if (!base) {
  console.error('usage: node tools/verify-site-pages.mjs <site base url>');
  process.exit(2);
}
let passed = 0, failed = 0;
const check = (ok, what, detail = '') => {
  ok ? passed++ : failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'}: ${what}${detail ? ` — ${detail}` : ''}`);
};

const statusText = () => page.ev(`(document.querySelector('#load-status')?.textContent || '').trim()`);
const overflow = () => page.ev(`(() => {
  const wide = [...document.querySelectorAll('body *')].filter(x => x.getBoundingClientRect().right > innerWidth + 2);
  return [document.documentElement.scrollWidth, innerWidth, wide.slice(0, 5).map(x => x.tagName.toLowerCase() + '.' + String(x.className).split(' ')[0])];
})()`);
let page;

async function open(path, width) {
  page = await launch({
    width, height: 900,
    ...(process.env.BROWSER === 'local' ? { profile: mkdtempSync(join(tmpdir(), 'drel-smoke-')) } : {})
  });
  await page.goto(base + path);
  await page.sleep(900);
}

async function finish(name) {
  const [scroll, inner, wide] = await overflow();
  check(scroll <= inner + 2, `${name}: the page does not overflow ${inner}px`, `scrollWidth ${scroll}${wide.length ? ' wide: ' + wide.join(', ') : ''}`);
  await page.shot(name);
  const errors = page.errors;
  await page.close();
  page = null;
  check(errors.length === 0, `${name}: no page errors were logged`, errors.join(' ; ').slice(0, 300));
}

try {
  for (const [width, lang] of [[390, ''], [1280, '?lang=en']]) {
    // Bridge API reference: the catalog mounts, the search narrows it.
    await open('/docs/bridge/' + lang, width);
    const bridgeReady = await page.waitFor(`!!document.querySelector('input[type=search]')`, 20000);
    const bridgeStatus = await statusText();
    check(bridgeReady, `bridge ${width}${lang ? ' en' : ''}: the interactive reference mounted`);
    check(!/unavailable|加载失败/i.test(bridgeStatus), `bridge ${width}${lang ? ' en' : ''}: no load error`, bridgeStatus.slice(0, 120));
    if (bridgeReady) {
      const total = await page.ev(`Number((document.querySelector('.rail-title')?.lastChild?.textContent || '0').replace(/\\D/g, ''))`);
      check(total >= 10, `bridge ${width}${lang ? ' en' : ''}: the catalog lists its groups`, `${total} groups`);
      const narrowed = await page.ev(`(() => {
        const input = document.querySelector('input[type=search]');
        input.value = 'haptic'; input.dispatchEvent(new Event('input', {bubbles: true}));
        return Number((document.querySelector('.rail-title')?.lastChild?.textContent || '0').replace(/\\D/g, ''));
      })()`);
      // Titles are translated, so only the count is compared across languages.
      check(narrowed >= 1 && narrowed < total, `bridge ${width}${lang ? ' en' : ''}: searching "haptic" narrows the list`, `${total} -> ${narrowed}`);
      await page.sleep(400);
    }
    await finish(`bridge-${width}${lang ? '-en' : ''}`);

    // Offline packages reference: the package view mounts with content.
    await open('/docs/offline/' + lang, width);
    const offlineReady = await page.waitFor(`!!document.querySelector('#interactive')?.children.length`, 20000);
    const offlineStatus = await statusText();
    const offlineParts = await page.ev(`document.querySelector('#interactive')?.querySelectorAll('a, button, article, section, details, li').length || 0`);
    check(offlineReady && offlineParts > 0, `offline ${width}${lang ? ' en' : ''}: the interactive view has content`, `${offlineParts} items`);
    check(!/unavailable|加载失败/i.test(offlineStatus), `offline ${width}${lang ? ' en' : ''}: no load error`, offlineStatus.slice(0, 120));
    await finish(`offline-${width}${lang ? '-en' : ''}`);

    // Self-hosted guide: the stored-content section parses and translates.
    await open('/self-hosted/', width);
    const mounted = await page.waitFor(`!document.querySelector('#cf-language').hidden`, 20000);
    check(mounted, `self-hosted ${width}: the language toggle mounted`);
    if (mounted) {
      const want = lang ? 'en' : 'zh-CN';
      await page.ev(`if(document.querySelector('#cloudflare').lang !== '${want}') document.querySelector('#cf-language').click()`);
      await page.sleep(600);
      // The long-content example is behind a disclosure on the setup page.
      await page.ev(`document.querySelector('#stored-content').closest('details').querySelector('summary').click()`);
      const guide = await page.ev(`(() => { const e = document.querySelector('#stored-content'); if (!e) return [false]; try { return [e.getClientRects().length > 0, JSON.parse(e.querySelector('pre').textContent).content.kind, e.innerText.includes('409'), document.querySelector('#cloudflare').lang]; } catch { return [true, 'bad json']; } })()`);
      check(guide[0] && guide[1] === 'markdown' && guide[2] && guide[3] === want, `self-hosted ${width} ${want}: the stored-content guide is present, valid and translated`, JSON.stringify(guide));
      await page.ev(`document.querySelector('.cf-help').scrollIntoView({block: 'start', behavior: 'instant'})`);
      await page.sleep(300);
    }
    await finish(`self-hosted-${width}${lang ? '-en' : ''}`);
  }
  for (const path of ['/', '/docs/', '/changelog/', '/docs/zh/', '/docs/versions/']) {
    await open(path, 390);
    if (path === '/docs/') {
      const matches = await page.ev(`(() => {
        const filter = document.querySelector('#filter');
        filter.value = 'Markdown';
        filter.dispatchEvent(new Event('input'));
        return [...document.querySelectorAll('section a')].filter(a => a.getClientRects().length).map(a => a.pathname);
      })()`);
      check(matches.includes('/docs/api/push-v2.md') && matches.includes('/docs/api/drel-selfhosted-push.md'),
        'API search finds both Markdown contracts');
    }
    if (path === '/changelog/') {
      check(await page.ev(`!!document.querySelector('.directory section time')`), 'public release notes were generated');
    }
    await finish(path === '/' ? 'home-390' : path.replace(/\//g, '-').slice(1, -1) + '-390');
  }
} finally {
  if (page) await page.close();
}
console.log(`Summary: ${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
