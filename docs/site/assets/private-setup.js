(() => {
  const panel = document.querySelector("#cloudflare");
  const toggle = panel.querySelector("#cf-language");
  const form = panel.querySelector("#cf-open");
  const error = panel.querySelector("#cf-error");
  const labels = [...document.querySelectorAll("[data-zh]")].map(el => [el, el.textContent]);
  function translate(zh) {
    for (const [el, en] of labels) el.textContent = zh ? el.dataset.zh : en;
    panel.lang = zh ? "zh-CN" : "en";
    toggle.textContent = zh ? "English" : "中文";
  }
  let chinese = /^zh/i.test(navigator.language);
  try {
    const saved = localStorage.getItem("drel-home-language");
    if (saved) chinese = saved === "zh";
  } catch { /* Storage is optional. */ }
  translate(chinese);
  toggle.hidden = false;
  toggle.onclick = () => translate(panel.lang === "en");
  const authorize = panel.querySelector("#cf-authorize");
  const manual = panel.querySelector("#cf-manual");
  const steps = panel.querySelector("#cf-instructions");
  if (authorize && location.origin === "https://drel.app") {
    fetch("/deploy/available", { cache: "no-store", redirect: "error" })
      .then(response => response.ok && response.json())
      .then(config => {
        if (!config?.enabled || steps.contains(document.activeElement)) return;
        authorize.hidden = false;
        steps.hidden = true;
        manual.onclick = () => {
          steps.hidden = !steps.hidden;
          manual.setAttribute("aria-expanded", String(!steps.hidden));
        };
      }).catch(() => { /* The template remains usable without OAuth. */ });
  }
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
