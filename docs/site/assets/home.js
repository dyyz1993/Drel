(() => {
  "use strict";
  const menu = document.querySelector("#menu");
  const language = document.querySelector("#language");
  const code = document.querySelector("#code");
  const tabs = document.querySelectorAll(".toolbar [aria-pressed]");
  const cards = document.querySelectorAll(".examples a");
  const copyButton = document.querySelector("#copy");
  const skillButton = document.querySelector(".install button");
  const labels = document.querySelectorAll("[data-zh]");
  const englishTitle = document.title;
  const endpoint = "https://api.drel.app/push";
  let chinese = /^zh/i.test(navigator.language);
  let selected = cards[0];
  let syntax = "cURL";

  const bridge = document.querySelector("#bridge");
  const stage = bridge.querySelector(".stage");
  const switches = bridge.querySelectorAll(".bridge-switch button");
  const nativeCode = document.querySelector("#native-code");
  const replay = document.querySelector("#replay");
  const bridgeCopy = document.querySelector("#bridge-copy");
  const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
  // These are displayed as source only. No authorization or device actions on the marketing page.
  function renderBridge() {
    const action = bridge.dataset.action;
    const examples = {
      share: {
        params: ['text: "' + (chinese ? "山间日出" : "First light") + '"', "url: location.href"],
        result: chinese ? "打开系统分享面板，分享目的地由用户选择。" : "The system share sheet lets the user choose a destination."
      },
      haptic: {
        params: ['style: "medium"'],
        result: chinese ? "收藏照片时，真机会轻振一下。这里用波纹表示触感。" : "Favoriting the photo triggers one tap on a device, shown as a ripple here."
      },
      clipboard: {
        params: ['action: "write"', "text: location.href", 'reason: "' + (chinese ? "复制照片链接" : "Copy photo link") + '"'],
        result: chinese ? "用户同意后，照片链接才会写入系统剪贴板。" : "The photo link is written to the clipboard only after consent."
      },
      fullscreen: {
        params: ["enabled: true"],
        result: chinese ? "隐藏容器工具栏，保留返回按钮，照片铺满屏幕。" : "The photo fills the display while the host keeps an exit control visible."
      }
    };
    const { params, result } = examples[action];
    nativeCode.textContent = 'await window.BarkBridge.callNative(\n  "' + action + '", {\n    ' +
      params.join(",\n    ") + '\n  }\n);';
    bridge.querySelector(".outcome").textContent = result;
    bridge.querySelector(".status").textContent = "";
    for (const button of switches) button.setAttribute("aria-pressed", button.dataset.action === action);
  }

  // A full replay starts with the notification. Switching examples goes straight to the tap.
  let observer;
  function play(full) {
    observer?.disconnect();
    stage.classList.remove("playing", "intro");
    if (reducedMotion.matches) return;
    void stage.offsetWidth;
    stage.classList.toggle("intro", full);
    stage.classList.add("playing");
  }
  for (const button of switches) {
    button.onclick = () => {
      bridge.dataset.action = button.dataset.action;
      renderBridge();
      play(false);
    };
  }
  replay.onclick = () => play(true);
  function playWhenVisible() {
    observer?.disconnect();
    if (!("IntersectionObserver" in window)) return play(true);
    observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.intersectionRatio >= .55)) play(true);
    }, { threshold: .55 });
    observer.observe(stage);
  }
  playWhenVisible();
  for (const link of document.querySelectorAll('a[href="#bridge"]')) {
    link.addEventListener("click", playWhenVisible);
  }
  bridge.querySelector(".bridge-switch").hidden = bridgeCopy.hidden = replay.hidden = false;
  attachCopy(bridgeCopy, nativeCode, bridge.querySelector(".status"));

  // Build all three examples from the same payload as the selected notification.
  function example() {
    const payload = {
      deviceKey: "YOUR_KEY",
      title: selected.querySelector("strong").textContent,
      body: selected.querySelector(".body").textContent,
      url: selected.dataset.url,
    };
    const json = JSON.stringify(payload, null, 2);
    const indent = json.replaceAll("\n", "\n  ");
    switch (syntax) {
      case "JavaScript":
        return `await fetch("${endpoint}", {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify(${indent})
});`;
      case "Python":
        return `import requests

response = requests.post("${endpoint}", json=${json}, timeout=10)
response.raise_for_status()`;
      default:
        return `curl ${endpoint} \\
  -H 'Content-Type: application/json' \\
  -d '${indent.replaceAll("'", "'\\''")}'`;
    }
  }

  function renderCode() {
    const lines = example().split("\n");
    code.replaceChildren();
    lines.forEach((text, i) => {
      const line = document.createElement("span");
      line.className = "line";
      line.dataset.n = i + 1;
      const tokens = text.split(/("[^"]*"|https:\/\/api\.drel\.app\/push|\b(?:curl|await|fetch|import|requests|JSON)\b)/g);
      tokens.forEach((token, index) => {
        if (index % 2 === 0) {
          line.append(token);
          return;
        }
        const span = document.createElement("span");
        span.className = token.includes(endpoint) ? "endpoint" : token.startsWith('"') ? "literal" : "keyword";
        span.textContent = token;
        line.append(span);
      });
      code.append(line);
      if (i < lines.length - 1) code.append("\n");
    });
    code.parentElement.scrollLeft = 0;
    document.querySelector(".editor .status").textContent = "";
  }

  function localize() {
    document.documentElement.lang = chinese ? "zh-CN" : "en";
    document.title = chinese ? "Drel — iPhone 推送与 Bridge API" : englishTitle;
    language.textContent = chinese ? "EN" : "中文";
    language.lang = chinese ? "en" : "zh-CN";
    menu.setAttribute("aria-label", chinese ? "菜单" : "Menu");
    copyButton.setAttribute("aria-label", chinese ? "复制代码" : "Copy code");
    for (const label of labels) {
      label.textContent = chinese ? label.dataset.zh : label.dataset.en;
      if (label.dataset.zhHref) label.href = chinese ? label.dataset.zhHref : label.dataset.enHref;
    }
    renderCode();
    renderBridge();
  }

  function attachCopy(button, source, status) {
    let timer;
    button.addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText(source.textContent);
        status.textContent = chinese ? "已复制" : "Copied to clipboard";
      } catch {
        const range = document.createRange();
        range.selectNodeContents(source);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        status.textContent = chinese ? "已选中，请手动复制" : "Text selected. Copy it manually.";
      }
      clearTimeout(timer);
      timer = setTimeout(() => { status.textContent = ""; }, 3000);
    });
  }

  for (const label of labels) {
    label.dataset.en = label.textContent;
    if (label.dataset.zhHref) label.dataset.enHref = label.getAttribute("href");
  }
  try {
    const stored = localStorage.getItem("drel-home-language");
    if (stored) chinese = stored === "zh";
  } catch { /* Storage is optional. */ }
  localize();
  language.onclick = () => {
    chinese = !chinese;
    localize();
    try { localStorage.setItem("drel-home-language", chinese ? "zh" : "en"); } catch {}
  };
  menu.onclick = () => menu.setAttribute("aria-expanded", menu.getAttribute("aria-expanded") !== "true");
  document.querySelector("nav").onclick = () => menu.setAttribute("aria-expanded", "false");
  document.addEventListener("keydown", event => {
    if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
      menu.setAttribute("aria-expanded", "false");
      menu.focus();
    }
  });
  for (const card of cards) {
    card.onclick = () => {
      selected = card;
      renderCode();
    };
  }
  for (const tab of tabs) {
    tab.onclick = () => {
      for (const item of tabs) item.setAttribute("aria-pressed", item === tab);
      syntax = tab.textContent;
      renderCode();
    };
  }
  attachCopy(copyButton, code, document.querySelector(".editor .status"));
  attachCopy(skillButton, document.querySelector(".install code"), skillButton.nextElementSibling);
  menu.hidden = language.hidden = skillButton.hidden = document.querySelector(".toolbar").hidden = false;
})();
