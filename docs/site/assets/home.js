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
    document.title = chinese ? "Drel — iPhone 推送通知与 Bark 兼容 API" : englishTitle;
    language.textContent = chinese ? "EN" : "中文";
    language.lang = chinese ? "en" : "zh-CN";
    menu.setAttribute("aria-label", chinese ? "菜单" : "Menu");
    copyButton.setAttribute("aria-label", chinese ? "复制代码" : "Copy code");
    for (const label of labels) {
      label.textContent = chinese ? label.dataset.zh : label.dataset.en;
      if (label.dataset.zhHref) label.href = chinese ? label.dataset.zhHref : label.dataset.enHref;
    }
    renderCode();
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
