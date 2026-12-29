(() => {
  const panel = document.querySelector("#cloudflare");
  const toggle = panel.querySelector("#cf-language");
  const form = panel.querySelector("#cf-open");
  const error = panel.querySelector("#cf-error");
  const labels = [...panel.querySelectorAll("[data-zh]")].map(el => [el, el.textContent]);
  function translate(zh) {
    for (const [el, en] of labels) el.textContent = zh ? el.dataset.zh : en;
    panel.lang = zh ? "zh-CN" : "en";
    toggle.textContent = zh ? "English" : "中文";
  }
  translate(navigator.language.toLowerCase().startsWith("zh"));
  toggle.hidden = false;
  toggle.onclick = () => translate(panel.lang === "en");
  form.hidden = false;
  form.onsubmit = event => {
    event.preventDefault();
    // Keep credentials, paths and arbitrary redirect targets off this public page.
    const host = form.querySelector("input").value.trim().toLowerCase()
      .replace(/^https:\/\//, "").replace(/\/$/, "");
    if (!/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){2}workers\.dev$/.test(host)) {
      error.hidden = false;
      return;
    }
    error.hidden = true;
    window.open("https://" + host + "/self-hosted/pair", "_blank", "noopener,noreferrer");
  };
})();
