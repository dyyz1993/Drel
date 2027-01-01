// Shared shell for the two progressive reference pages. The English guide stays
// accessible until the data, navigation and first detail view have all loaded.
export const $ = (selector, root = document) => root.querySelector(selector);
export function el(tag, cls = '', ...children) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children.filter(child => child != null));
  return node;
}

const paths = {
  globe: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M2 12h20M12 2q-9 10 0 20 9-10 0-20Z',
  arrow: 'M5 12h14m-6-6 6 6-6 6',
  up: 'M5 19 19 5M6 5h13v13',
  copy: 'M9 9h12v12H9zM4 15H3V3h12v1',
  link: 'M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7L12 5m2 6a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7L12 19',
  search: 'M18 10a8 8 0 1 1-16 0 8 8 0 1 1 16 0m-2 6 6 6',
  down: 'm6 9 6 6 6-6',
  tick: 'm4 12 5 5L20 6',
  info: 'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M12 16v-5h-1m1-4v.5',
  box: 'm3 7 9-5 9 5v10l-9 5-9-5ZM3 7l9 5 9-5m-9 5v10M7.5 4.5l9 5',
  wifi: 'M2 8q10-9 20 0M5 12q7-6 14 0m-11 4q4-3.5 8 0m-4 3v.5',
  data: 'M3 4h18v16H3ZM3 10h18M3 15h18M10 10v10',
  download: 'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',
  file: 'M5 2h9l5 5v15H5ZM14 2v6h5M9 12h6m-6 4h5',
  code: 'm7 7-5 5 5 5M17 7l5 5-5 5M14 4l-4 16',
  shield: 'M12 2 3 6v6q1 7 9 10 8-3 9-10V6Zm-4 10 3 3 5-6',
  folder: 'M3 19V5h6l2 3h10v11ZM3 11h18',
  close: 'm5 5 14 14M5 19 19 5',
};

export function icon(name, size = 16) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  const path = document.createElementNS(ns, 'path');
  for (const [key, value] of Object.entries({width: size, height: size, viewBox: '0 0 24 24', fill: 'none',
    stroke: 'currentColor', 'stroke-width': 1.8, 'stroke-linecap': 'round', 'stroke-linejoin': 'round',
    'aria-hidden': 'true'})) svg.setAttribute(key, value);
  path.setAttribute('d', paths[name]);
  svg.append(path);
  return svg;
}

export function link(href, cls, ...children) {
  const a = el('a', cls, ...children);
  a.href = href;
  return a;
}

export function button(onclick, cls, ...children) {
  const node = el('button', cls, ...children);
  node.type = 'button';
  node.addEventListener('click', onclick);
  return node;
}

const preference = 'drel-home-language';
let lang = new URL(location.href).searchParams.get('lang');
if (!['en', 'zh'].includes(lang)) {
  try { lang = localStorage.getItem(preference); } catch {}
}
export let zh = lang === 'zh' || (lang !== 'en' && /^zh/i.test(navigator.language));
export const t = (chinese, english) => zh ? chinese : english;

let clearFeedback;
export function copyButton(value, label, cls = 'copy', glyph = 'copy') {
  return button(async () => {
    try {
      await navigator.clipboard.writeText(value);
      $('#feedback').textContent = t('已复制', 'Copied');
      clearTimeout(clearFeedback);
      clearFeedback = setTimeout(() => { $('#feedback').textContent = ''; }, 1600);
    } catch {
      window.prompt(t('请手动复制', 'Copy manually'), value);
    }
  }, cls, icon(glyph), label);
}

export function crumb(parts, id) {
  const url = new URL(location.pathname, location.origin);
  url.searchParams.set('lang', t('zh', 'en'));
  url.hash = id;
  return el('div', 'crumb', el('span', '', ...parts.flatMap((part, n) => n ? [' / ', part] : [part])),
    copyButton(url.href, t('复制链接', 'Copy link'), 'permalink', 'link'));
}

export function notesLink() {
  return link('#guide', 'text-link', t('查看完整说明（英文）', 'Full guide'), icon('down'));
}

// Restrict data loads to the current site, including redirects. No sign-in
// cookies or other credentials are needed to read these public resources.
export async function load(path, signal) {
  const response = await fetch(path, {mode: 'same-origin', credentials: 'omit', cache: 'no-cache', signal});
  if (!response.ok) throw new Error(`${path} · HTTP ${response.status}`);
  return response;
}

export async function mount(path, render, guideName) {
  const guide = $('#guide');
  const surface = $('#interactive');
  const language = $('.locale');
  const originalTitle = $('summary', guide).textContent;
  const labels = [...document.querySelectorAll('[data-zh]')].map(node => [node, node.textContent]);
  let data;
  function draw() {
    document.documentElement.lang = t('zh-CN', 'en');
    for (const [node, en] of labels) node.textContent = t(node.dataset.zh, en);
    $('.docs-link').href = t('/docs/zh/', '/docs/');
    $('.skip').textContent = t('跳到正文', 'Skip to content');
    language.replaceChildren(icon('globe'), t('EN', '中文'));
    language.setAttribute('aria-label', t('EN · Switch to English', '中文 · 切换到中文'));
    $('.docs-main', guide).lang = 'en';
    $('summary', guide).textContent = t(guideName + '（英文）', originalTitle);
    for (const item of document.querySelectorAll('.bar nav a:not(.extra)')) {
      item.search = '?lang=' + t('zh', 'en');
    }
    render(surface, data);
  }
  try {
    data = await (await load(path)).json();
    if (data.schemaVersion !== 1) throw new Error('Unsupported version');
    draw();
  } catch (error) {
    $('#load-status').textContent = t('交互内容加载失败。下方可继续查阅英文指南。', 'Interactive view unavailable. The guide below is still available.');
    console.warn('Reference unavailable', error);
    return;
  }
  $('.fallback').hidden = true;
  language.hidden = surface.hidden = false;
  guide.open = location.hash === '#guide';
  if (guide.open) guide.scrollIntoView();
  language.addEventListener('click', () => {
    zh = !zh;
    const value = t('zh', 'en');
    try { localStorage.setItem(preference, value); } catch {}
    const url = new URL(location.href);
    url.searchParams.set('lang', value);
    history.replaceState(null, '', url);
    draw();
  });
  window.addEventListener('hashchange', () => {
    if (location.hash === '#guide') {
      guide.open = true;
      guide.scrollIntoView();
    } else if (location.hash !== '#content') {
      draw();
      window.scrollTo(0, 0);
      $('h1', surface)?.focus({preventScroll: true});
    }
  });
}

// The same index is a sticky sidebar on desktop and a disclosure on narrow
// screens. Keep it in the natural tab order, including after a language change.
export function sidebar(title, current, content) {
  const small = matchMedia('(max-width: 760px)');
  const toggle = button(() => setOpen(toggle.getAttribute('aria-expanded') !== 'true'),
    'index-toggle', el('span', '', title), el('strong', '', current), icon('down'));
  toggle.setAttribute('aria-controls', 'directory');
  content.id = 'directory';
  function setOpen(open) {
    toggle.setAttribute('aria-expanded', String(open));
    content.classList.toggle('expanded', open);
  }
  setOpen(false);
  content.addEventListener('click', event => {
    if (small.matches && event.target.closest('a')) setOpen(false);
  });
  return el('aside', 'rail', toggle, content);
}
