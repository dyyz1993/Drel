(() => {
  // Preserve bookmarked sections from the previous home page.
  if (["#how", "#bridge", "#try", "#path"].includes(location.hash)) {
    location.replace("/demo/" + location.hash);
    return;
  }
  const language = document.querySelector("#language");
  const labels = document.querySelectorAll("[data-zh], [data-zh-href]");
  const title = document.title;
  let zh = /^zh/i.test(navigator.language);
  try {
    const saved = localStorage.getItem("drel-home-language");
    if (saved) zh = saved === "zh";
  } catch { /* Storage is optional. */ }

  for (const item of labels) {
    item.dataset.en = item.textContent;
    if (item.dataset.zhHref) item.dataset.enHref = item.getAttribute("href");
  }
  function translate() {
    document.documentElement.lang = zh ? "zh-CN" : "en";
    document.title = zh ? "Drel — iPhone 推送与应用" : title;
    language.textContent = zh ? "EN" : "中文";
    language.lang = zh ? "en" : "zh-CN";
    for (const item of labels) {
      const data = item.dataset;
      if (data.zh !== undefined) item.textContent = zh ? data.zh : data.en;
      if (data.zhHref) item.href = zh ? data.zhHref : data.enHref;
    }
  }
  translate();
  language.hidden = false;
  language.onclick = () => {
    zh = !zh;
    translate();
    try { localStorage.setItem("drel-home-language", zh ? "zh" : "en"); } catch {}
  };

  const notice = document.querySelector(".alert");
  const trip = document.querySelector("#trip");
  const back = trip.querySelector(".close");
  function showApp(open) {
    notice.setAttribute("aria-expanded", String(open));
    trip.inert = !open;
    notice.inert = open;
    (open ? back : notice).focus({preventScroll: true});
  }
  notice.onclick = () => showApp(true);
  back.onclick = () => showApp(false);
  trip.onkeydown = event => {
    if (event.key === "Escape") showApp(false);
  };
})();
