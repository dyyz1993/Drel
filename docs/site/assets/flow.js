// 「数据怎么流」点击动画组件：一条通知 / 一个应用经过哪几站，Drel 经手了什么。
// 页面里每个 .flow[data-flow] 自挂载成一个播放器；文案按最近的 [lang] 祖先选中英文，
// 祖先的 lang 变了（站点右上角的语言开关）就整段换成新语言重画。
// 唯一源文件：docs/site/assets/flow.js；一键部署的快照从这里取，由 Worker 以 /flow.js 提供给配对页。
// data-narration="caption"（默认）：说明条在下方；"bubble"：到站在站点下弹气泡（窄屏自动退回说明条）。
(() => {
  "use strict";

  // 图标全部是内联 SVG，1.7px 单线，跟随 currentColor。
  const I = {
    script: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="4.5" width="18" height="15" rx="3"/><path d="M7 10l3 2.5L7 15M12.5 15H17"/></svg>',
    assistant: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="7" width="16" height="12" rx="4"/><path d="M12 7V4.2M8.5 12.5v1.5M15.5 12.5v1.5M9 16h6"/><circle cx="12" cy="3.2" r="1"/></svg>',
    worker: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M7 9a4.5 4.5 0 0 1 8.8-1.3A3.8 3.8 0 0 1 16.2 15H7a3 3 0 0 1 0-6z"/><path d="M9 18.5h6"/></svg>',
    apple: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 14v7"/><path d="M8.5 21h7"/><circle cx="12" cy="9.5" r="2.2"/><path d="M6.8 4.8a6.2 6.2 0 0 0 0 9.4M17.2 4.8a6.2 6.2 0 0 1 0 9.4"/></svg>',
    phone: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="6.5" y="3" width="11" height="18" rx="3"/><path d="M10.5 6h3"/><path d="M11 17.5h2"/></svg>',
    drel: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 8.5h16v7H4z"/><path d="M12 8.5v7" stroke-dasharray="2 2.4"/><path d="M7 12h2.5M14.5 12H17"/></svg>',
    play: '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 4.8v14.4l12-7.2z"/></svg>',
    stop: '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>',
    again: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 12a8 8 0 1 0 2.6-5.9"/><path d="M4 4v5h5"/></svg>'
  };

  // 两个故事。每一站只说「谁经手什么」；Drel 那一行是它真正拿到的东西。
  // 表格行是 [谁, 经手什么, 是否 Drel]。
  const COPY = {
    zh: {
      tabsLabel: "看哪一种", details: "谁经手什么（一览）", chip: "令牌",
      play: "播放路径", stop: "停止", again: "再走一遍",
      idle: cta => `点「${cta}」，看它经过哪里。`, step: (n, total, text) => `第 ${n} 步，共 ${total} 步：${text}`,
      installed: "已下载，可离线打开", installedBubble: "<b>已下载并安装</b>，断网也能打开。",
      drel: { name: "Drel 官方", tag: "只发令牌", bubble: "<b>只发令牌</b>：每小时给你的 Worker 一张送信令牌。<b>拿不到</b>：消息、收件人、设备。" },
      stories: [
        {
          name: "发一条通知", cta: "发一条试试",
          stations: [
            { icon: "script", name: "你的脚本", sub: "或快捷指令", sees: "发出通知", bubble: "<b>经手</b>：你写的标题和正文。只在你自己的账户里。" },
            { icon: "worker", name: "你的 Worker", sub: "Cloudflare", sees: "贴上令牌，发给 Apple", bubble: "<b>经手</b>：通知；向 Drel 要一张令牌后发给 Apple。" },
            { icon: "apple", name: "Apple", sub: "推送服务", sees: "只负责投递", bubble: "<b>经手</b>：通知和令牌，负责投递。" },
            { icon: "phone", name: "你的 iPhone", sub: "", sees: "收到通知", bubble: "<b>收到通知</b>，显示标题和正文。" }
          ],
          steps: [
            "你的脚本把标题和正文发给你的 Worker。这一段只在你自己的 Cloudflare 账户里。",
            "Worker 向 Drel 官方要一张送信令牌——这是全程唯一一次和 Drel 打交道。Drel 只知道「有人来要过令牌」，拿不到消息、收件人和设备。",
            "Worker 把通知和令牌一起交给 Apple。Apple 只负责把通知投递出去。",
            "iPhone 收到通知。通知从头到尾没有经过 Drel 的服务器。"
          ],
          table: [
            ["你的脚本", "你写的标题和正文"],
            ["你的 Worker", "通知；向 Drel 要令牌后交给 Apple"],
            ["Drel 官方", "只发令牌；通知、收件人、设备都不经过它", true],
            ["Apple", "投递通知"],
            ["你的 iPhone", "收到通知"]
          ]
        },
        {
          name: "发布一个应用", cta: "发布一个试试", download: true,
          stations: [
            { icon: "assistant", name: "AI 助手", sub: "通过 MCP", sees: "推来应用包", bubble: "<b>经手</b>：调用 publish_offline_app，把应用包（index.html 和资源文件）推给你的 Worker。需要配对时给你的发布令牌。" },
            { icon: "worker", name: "你的 Worker", sub: "Cloudflare", sees: "存应用，发安装通知", bubble: "<b>经手</b>：把应用包存进自己的存储、签一份清单，再发一条安装通知。" },
            { icon: "apple", name: "Apple", sub: "推送服务", sees: "只负责投递", bubble: "<b>经手</b>：安装通知和令牌，负责投递。" },
            { icon: "phone", name: "你的 iPhone", sub: "", sees: "下载并安装", bubble: "<b>点开通知、确认安装</b>，从你的 Worker 下载并校验应用包。" }
          ],
          steps: [
            "你的 AI 助手（或别的 MCP 客户端）把应用包推给你的 Worker：index.html 和资源文件，最多 64 个、共 1 MiB。要有配对时给你的发布令牌，别人发不了。",
            "Worker 把应用包存进自己的存储、签一份清单，然后发一条安装通知——和发通知是同一条路：先向 Drel 官方要一张送信令牌。Drel 拿不到应用和设备。",
            "安装通知和令牌一起交给 Apple。Apple 只负责把通知投递出去。",
            "iPhone 收到安装通知。点开它、确认安装，手机直接从你的 Worker 取应用包。",
            "清单和应用包都只存在你自己的 Worker 里，Drel 不经手；手机逐个文件校验后安装，装好断网也能打开。"
          ],
          table: [
            ["AI 助手（MCP）", "推来应用包：最多 64 个文件、共 1 MiB"],
            ["你的 Worker", "存应用包、签清单、发安装通知"],
            ["Drel 官方", "只发令牌；应用、设备都不经过它", true],
            ["Apple", "投递安装通知"],
            ["你的 iPhone", "点开通知后从你的 Worker 下载、校验并安装，之后可离线打开"]
          ]
        }
      ]
    },
    en: {
      tabsLabel: "Which journey", details: "Who handles what (at a glance)", chip: "Token",
      play: "Play the path", stop: "Stop", again: "Play again",
      idle: cta => `Press “${cta}” to see where it goes.`, step: (n, total, text) => `Step ${n} of ${total}: ${text}`,
      installed: "Downloaded; opens offline", installedBubble: "<b>Downloaded and installed.</b> Opens offline too.",
      drel: { name: "Drel", tag: "Issues tokens only", bubble: "<b>Issues tokens only</b>: one delivery token an hour for your Worker. <b>Never sees</b>: messages, recipients, devices." },
      stories: [
        {
          name: "Send a notification", cta: "Try a notification",
          stations: [
            { icon: "script", name: "Your script", sub: "or a shortcut", sees: "sends the notification", bubble: "<b>Handles</b>: the title and body you wrote. Inside your own account only." },
            { icon: "worker", name: "Your Worker", sub: "Cloudflare", sees: "attaches the token, sends it to Apple", bubble: "<b>Handles</b>: the notification; asks Drel for a token, then sends both to Apple." },
            { icon: "apple", name: "Apple", sub: "push service", sees: "delivery only", bubble: "<b>Handles</b>: the notification and the token, and delivers it." },
            { icon: "phone", name: "Your iPhone", sub: "", sees: "receives it", bubble: "<b>Receives the notification</b> and shows the title and body." }
          ],
          steps: [
            "Your script sends the title and body to your Worker. This leg stays inside your own Cloudflare account.",
            "The Worker asks Drel for a delivery token. This is the only contact with Drel on the whole trip. Drel learns only that someone asked for a token; it never sees the message, the recipient or the device.",
            "The Worker hands the notification and the token to Apple. Apple only delivers the notification.",
            "The iPhone receives the notification. It never passed through a Drel server."
          ],
          table: [
            ["Your script", "The title and body you wrote"],
            ["Your Worker", "The notification; asks Drel for a token, then passes both to Apple"],
            ["Drel", "Issues the token only; the notification, recipient and device never pass through it", true],
            ["Apple", "Delivers the notification"],
            ["Your iPhone", "Receives the notification"]
          ]
        },
        {
          name: "Publish an app", cta: "Try publishing an app", download: true,
          stations: [
            { icon: "assistant", name: "AI assistant", sub: "through MCP", sees: "pushes the app package", bubble: "<b>Handles</b>: calls publish_offline_app and pushes the app package (index.html and its assets) to your Worker. Needs the publish token from pairing." },
            { icon: "worker", name: "Your Worker", sub: "Cloudflare", sees: "stores the app, sends an install notification", bubble: "<b>Handles</b>: stores the package in its own storage, signs a manifest, then sends an install notification." },
            { icon: "apple", name: "Apple", sub: "push service", sees: "delivery only", bubble: "<b>Handles</b>: the install notification and the token, and delivers it." },
            { icon: "phone", name: "Your iPhone", sub: "", sees: "downloads and installs", bubble: "<b>Taps the notification, confirms</b>, then downloads and verifies the package from your Worker." }
          ],
          steps: [
            "Your AI assistant (or any MCP client) pushes the app package to your Worker: index.html and its assets, up to 64 files and 1 MiB in total. It needs the publish token from pairing, so nobody else can publish.",
            "The Worker stores the package in its own storage, signs a manifest, then sends an install notification. It takes the same road as a notification: first it asks Drel for a delivery token. Drel never sees the app or the device.",
            "The install notification and the token go to Apple together. Apple only delivers the notification.",
            "The iPhone receives the install notification. Tap it, confirm, and the phone fetches the package straight from your Worker.",
            "The manifest and the package live only in your own Worker; Drel never handles them. The phone verifies every file before installing, and the app opens offline once installed."
          ],
          table: [
            ["AI assistant (MCP)", "Pushes the package: up to 64 files, 1 MiB in total"],
            ["Your Worker", "Stores the package, signs the manifest, sends the install notification"],
            ["Drel", "Issues the token only; the app and the device never pass through it", true],
            ["Apple", "Delivers the install notification"],
            ["Your iPhone", "Downloads, verifies and installs from your Worker after the tap; opens offline afterwards"]
          ]
        }
      ]
    }
  };

  const reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const ease = t => (t < .5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2);
  const esc = s => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");
  const chip = text => `<rect x="-21" y="-11" width="42" height="22" rx="8"/><text text-anchor="middle" dominant-baseline="central" y="1">${esc(text)}</text>`;
  const icon = name => I[name] || "";

  // 文案语言跟最近的 [lang] 祖亲走；没有就退到 <html lang> 和浏览器语言。
  function langOwner(root) {
    return root.closest("[lang]") || document.documentElement;
  }
  function languageOf(owner) {
    const code = (owner.getAttribute("lang") || navigator.language || "en").toLowerCase();
    return code.startsWith("zh") ? "zh" : "en";
  }

  function stationHTML(story) {
    return story.stations.map(s =>
      `<div class="station"><div class="icon">${icon(s.icon)}</div><div class="name">${esc(s.name)}</div>` +
      (s.sub ? `<div class="sub">${esc(s.sub)}</div>` : "") +
      `<div class="sees">${esc(s.sees)}</div><div class="bubble" role="note">${s.bubble}</div></div>`
    ).join("");
  }
  function tableHTML(story) {
    return story.table.map(([who, what, isDrel]) =>
      `<tr${isDrel ? ' class="drel-row"' : ""}><th scope="row">${esc(who)}</th><td>${esc(what)}</td></tr>`
    ).join("");
  }

  function mount(root) {
    const narration = root.getAttribute("data-narration") === "bubble" ? "bubble" : "caption";
    root.setAttribute("data-narration", narration);
    const owner = langOwner(root);
    let copy = COPY[languageOf(owner)], story = copy.stories[0], storyIndex = 0;
    root.innerHTML =
      `<div class="flow-head"><div class="stories" role="tablist" aria-label="${esc(copy.tabsLabel)}">` +
      copy.stories.map((s, i) => `<button type="button" role="tab" aria-selected="${i === 0}" data-story="${i}">${esc(s.name)}</button>`).join("") +
      `</div><button type="button" class="play" aria-label="${esc(copy.play)}"></button></div>` +
      `<div class="flow-stage"><svg class="wires" aria-hidden="true"></svg><div class="flow-track"></div>` +
      `<div class="flow-drel"><div class="drel"><div class="icon">${I.drel}</div><div class="name">${esc(copy.drel.name)}</div>` +
      `<span class="tag">${esc(copy.drel.tag)}</span><div class="bubble" role="note">${copy.drel.bubble}</div></div></div>` +
      `<svg class="movers" aria-hidden="true"></svg></div>` +
      `<div class="flow-caption"><div class="step" aria-hidden="true">·</div><p aria-live="polite"></p></div>` +
      `<details><summary>${esc(copy.details)}</summary><table><tbody></tbody></table></details>`;
    const stage = root.querySelector(".flow-stage"), track = root.querySelector(".flow-track");
    const wires = root.querySelector(".wires"), movers = root.querySelector(".movers");
    const button = root.querySelector(".play"), caption = root.querySelector(".flow-caption");
    const stepBox = caption.querySelector(".step"), text = caption.querySelector("p");
    const drel = root.querySelector(".drel"), tabs = [...root.querySelectorAll(".stories button")];
    const drelName = drel.querySelector(".name"), drelTag = drel.querySelector(".tag"), drelBubble = drel.querySelector(".bubble");
    let stationEls = [], run = 0, timer = null, busy = false;

    function setCopy() {
      copy = COPY[languageOf(owner)];
      story = copy.stories[storyIndex];
      root.querySelector(".stories").setAttribute("aria-label", copy.tabsLabel);
      tabs.forEach((t, k) => { t.textContent = copy.stories[k].name; });
      drelName.textContent = copy.drel.name; drelTag.textContent = copy.drel.tag; drelBubble.innerHTML = copy.drel.bubble;
      root.querySelector("summary").textContent = copy.details;
    }
    function loadStory(i) {
      storyIndex = i; story = copy.stories[i];
      // 胶囊高亮只认 aria-selected（flow.css）：换了故事，选中态要跟着换
      tabs.forEach((t, k) => t.setAttribute("aria-selected", String(k === i)));
      root.classList.remove("playing");
      setState("idle");
      track.innerHTML = stationHTML(story);
      stationEls = [...track.querySelectorAll(".station")];
      root.querySelector("tbody").innerHTML = tableHTML(story);
      stage.classList.toggle("has-return", !!story.download);
      drel.classList.remove("on");
      reset();
      fitCaption();
    }
    // 说明条按这个故事的每一句里最高的那句留位：换句时卡片不跳动
    function fitCaption() {
      const current = text.textContent;
      text.style.minHeight = "0";
      let tallest = 0;
      story.steps.concat([idleText()]).forEach(t => { text.textContent = t; tallest = Math.max(tallest, text.scrollHeight); });
      text.textContent = current;
      text.style.minHeight = tallest ? tallest + "px" : "";
    }
    // 连线、信封、令牌：几何量自真实的站点位置，所以任何宽度下都对得上
    function geometry() {
      const s = stage.getBoundingClientRect();
      const c = stationEls.map(el => {
        const r = el.querySelector(".icon").getBoundingClientRect();
        return { x: r.left - s.left + r.width / 2, y: r.top - s.top + r.height / 2, bottom: r.bottom - s.top, top: r.top - s.top };
      });
      const d = drel.querySelector(".icon").getBoundingClientRect();
      return { w: s.width, h: s.height, c, drel: { x: d.left - s.left + d.width / 2, top: d.top - s.top } };
    }
    function draw(force) {
      if (busy && !force) return; // 播放中不重绘（字体会触发的重绘会把走动中的节点丢掉）；play() 自己量几何时除外
      const g = geometry(), c = g.c, k = g.w < 480 ? .78 : 1;
      const box = `0 0 ${g.w} ${g.h}`;
      const ret = story.download ? `<path class="return" d="M${c[1].x} ${c[1].top - 10}Q${(c[1].x + c[3].x) / 2} ${c[1].top - 92} ${c[3].x} ${c[3].top - 10}"/>` : "";
      wires.setAttribute("viewBox", box); movers.setAttribute("viewBox", box);
      wires.innerHTML =
        `<path class="base" d="M${c[0].x} ${c[0].y}H${c[3].x}"/>` +
        `<path class="trail" d="M${c[0].x} ${c[0].y}H${c[3].x}" stroke-dasharray="0 2000"/>` +
        ret +
        `<path class="dash" d="M${c[1].x} ${c[1].bottom + 4}V${g.drel.top - 4}"/>`;
      movers.innerHTML =
        `<g class="token" opacity="0" transform="translate(${g.drel.x} ${g.drel.top - 24})">${chip(copy.chip)}</g>` +
        `<g class="pkg" opacity="0" transform="translate(${c[1].x} ${c[1].top - 10})"><g transform="scale(${k})"><circle class="body" r="14"/><path class="glyph" d="M-6 -3.5l6-3.2 6 3.2v7l-6 3.2-6-3.2zM-6 -3.5l6 3.2 6-3.2M0 0v6.7"/></g></g>` +
        `<g class="msg" transform="translate(${c[0].x} ${c[0].y})" opacity="0"><g transform="scale(${k})">` +
          `<circle class="body" r="15"/><path class="glyph" d="M-6.5 -4.5h13v9h-13zM-6.5 -4.5l6.5 5 6.5-5"/>` +
          `<g class="pass" transform="translate(17 -13) rotate(-8)">${chip(copy.chip)}</g>` +
        `</g></g>`;
    }
    const wait = (ms, id) =>
      // 读说明的时间不随动效偏好缩短；缩短的只是位移（见 tween）。
      new Promise(resolve => { timer = setTimeout(() => resolve(run === id), ms); });
    // 轨道的留白过渡结束（或最迟 600ms）才算落定；用定时器等会早于过渡结束，量出来的几何就是错的
    function settled(el) {
      return new Promise(resolve => {
        let done = false;
        const end = () => { if (!done) { done = true; resolve(); } };
        el.addEventListener("transitionend", e => { if (e.target === el && e.propertyName === "padding-bottom") end(); });
        setTimeout(end, 600);
      });
    }
    function tween(ms, id, onFrame) {
      return new Promise(resolve => {
        if (reduceMotion) { onFrame(1); resolve(run === id); return; }
        const t0 = performance.now();
        (function frame(now) {
          if (run !== id) { resolve(false); return; }
          const t = Math.min(1, (now - t0) / ms);
          onFrame(ease(t));
          if (t < 1) requestAnimationFrame(frame); else resolve(true);
        })(t0);
      });
    }
    const place = (el, x, y) => el.setAttribute("transform", `translate(${x} ${y})`);
    const idleText = () => copy.idle(story.cta);
    function say(i) {
      const total = story.steps.length;
      caption.classList.toggle("done", i >= 0);
      stepBox.textContent = i < 0 ? "·" : `${i + 1}/${total}`;
      text.textContent = i < 0 ? idleText() : story.steps[i];
      button.setAttribute("aria-label", i < 0 ? copy.play : copy.step(i + 1, total, story.steps[i]));
    }
    function reset() {
      stationEls.concat([drel]).forEach(el => el.classList.remove("seen", "on"));
      root.querySelectorAll(".bubble").forEach(b => b.classList.remove("show"));
      wires.querySelectorAll(".return").forEach(p => p.classList.remove("on"));
      say(-1);
    }
    function arrive(i, showBubble) {
      const el = stationEls[i];
      el.classList.add("seen");
      if (showBubble) { const b = el.querySelector(".bubble"); if (b) b.classList.add("show"); }
    }
    function setState(state) {
      button.dataset.state = state;
      const ic = { idle: I.play, playing: I.stop, done: I.again }[state];
      const words = { idle: story.cta, playing: copy.stop, done: copy.again }[state];
      button.innerHTML = ic + `<span>${esc(words)}</span>`;
      button.setAttribute("aria-label", state === "idle" ? copy.play : words);
    }
    function stop() { run++; clearTimeout(timer); busy = false; setState("done"); }

    async function play() {
      run++;
      const id = run;
      clearTimeout(timer);
      reset();
      setState("playing");
      root.classList.add("playing");
      const bubble = narration === "bubble";
      // 气泡模式先给气泡腾出位置（卡片长高），等这次布局变化落定，再量几何、再动。
      if (bubble && !reduceMotion) { await settled(track); if (!await wait(0, id)) return; }
      busy = true;
      draw(true);
      const g = geometry(), c = g.c, k = g.w < 480 ? .78 : 1;
      const msg = movers.querySelector(".msg"), token = movers.querySelector(".token"), pkg = movers.querySelector(".pkg");
      const trail = wires.querySelector(".trail"), dash = wires.querySelector(".dash"), ret = wires.querySelector(".return");
      const total = story.steps.length;
      // 令牌 tag 在信封上的位置（贴在右上角）；令牌 chip 飘到那里再换成贴纸
      const pass = { x: c[1].x + 17 * k, y: c[1].y - 13 * k };
      msg.setAttribute("opacity", "0");
      msg.classList.remove("carried");
      place(msg, c[0].x, c[0].y);
      arrive(0, bubble);
      say(0);
      // 先让浏览器记下起点，再淡入，否则没有过渡
      requestAnimationFrame(() => msg.setAttribute("opacity", "1"));
      if (!await wait(700, id)) return;

      // 1 → 2：交给 Worker
      if (!await tween(550, id, t => {
        const x = c[0].x + (c[1].x - c[0].x) * t; place(msg, x, c[0].y); trail.setAttribute("stroke-dasharray", `${x - c[0].x} 2000`);
      })) return;
      arrive(1, false);
      // 向 Drel 要令牌：Drel 只在这一刻出现，令牌 tag 从它那里飘到信封上
      dash.classList.add("on"); drel.classList.add("on");
      token.setAttribute("opacity", "1");
      say(1);
      if (!await tween(450, id, t => {
        place(token, g.drel.x + (pass.x - g.drel.x) * t, (g.drel.top - 24) + (pass.y - (g.drel.top - 24)) * t);
      })) return;
      token.setAttribute("opacity", "0");
      msg.classList.add("carried"); // 令牌贴到消息上
      if (bubble) { stationEls[1].querySelector(".bubble").classList.add("show"); drelBubble.classList.add("show"); }
      if (!await wait(1300, id)) return;

      // 2 → 3：带着令牌交给 Apple，令牌在 Apple 交出去；Drel 到此为止
      drel.classList.remove("on");
      if (!await tween(550, id, t => {
        const x = c[1].x + (c[2].x - c[1].x) * t; place(msg, x, c[0].y); trail.setAttribute("stroke-dasharray", `${x - c[0].x} 2000`);
      })) return;
      arrive(2, bubble);
      msg.classList.remove("carried");
      say(2);
      if (!await wait(1000, id)) return;

      // 3 → 4：到 iPhone
      if (!await tween(550, id, t => {
        const x = c[2].x + (c[3].x - c[2].x) * t; place(msg, x, c[0].y); trail.setAttribute("stroke-dasharray", `${x - c[0].x} 2000`);
      })) return;
      arrive(3, bubble);
      msg.setAttribute("opacity", "0");
      say(3);
      if (!await wait(900, id)) return;

      // 发布应用：iPhone 点开通知后，从你的 Worker 下载应用（回程弧线）
      if (story.download && ret) {
        ret.classList.add("on");
        say(4);
        pkg.setAttribute("opacity", "1");
        const len = ret.getTotalLength();
        if (!await tween(900, id, t => {
          const p = ret.getPointAtLength(len * t); place(pkg, p.x, p.y);
        })) return;
        pkg.setAttribute("opacity", "0");
        stationEls[3].querySelector(".sees").textContent = copy.installed;
        if (bubble) stationEls[3].querySelector(".bubble").innerHTML = copy.installedBubble;
        if (!await wait(600, id)) return;
      }
      busy = false;
      setState("done");
    }

    button.addEventListener("click", () => {
      if (button.dataset.state === "playing") { stop(); return; }
      play();
    });
    tabs.forEach(t => t.addEventListener("click", () => { stop(); loadStory(Number(t.getAttribute("data-story"))); draw(); }));
    // 语言开关改的是最近 [lang] 祖先的 lang：整段换成新语言重画（播放中的先停）。
    new MutationObserver(() => {
      const next = COPY[languageOf(owner)];
      if (next === copy) return;
      stop();
      copy = next;
      setCopy();
      loadStory(storyIndex);
      draw();
    }).observe(owner, { attributes: true, attributeFilter: ["lang"] });
    const redraw = () => { if (busy) return; fitCaption(); draw(); };
    window.addEventListener("resize", redraw);
    setState("idle");
    setCopy();
    loadStory(0);
    draw();
    // 字体和布局稳定后再量一次（只在还没开始播放时）
    if (document.fonts && document.fonts.ready) document.fonts.ready.then(redraw);
  }

  document.querySelectorAll(".flow[data-flow]").forEach(mount);
})();
