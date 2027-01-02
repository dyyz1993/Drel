(() => {
  // Preserve bookmarked sections from the previous home page.
  if (location.pathname === "/" && ["#how", "#bridge", "#try", "#path"].includes(location.hash)) {
    location.replace("/demo/" + location.hash);
    return;
  }
  const language = document.querySelector("#language");
  const labels = document.querySelectorAll("[data-zh], [data-zh-href]");
  const filter = document.querySelector("#filter");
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
    if (filter) {
      filter.placeholder = zh ? "搜索文档目录" : "Search docs";
      filter.setAttribute("aria-label", filter.placeholder);
    }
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

  if (filter) {
    filter.hidden = false;
    filter.oninput = () => {
      const query = filter.value.trim().toLowerCase();
      let found = false;
      for (const group of document.querySelectorAll(".directory section")) {
        const heading = group.querySelector("h2").dataset;
        let visible = false;
        for (const link of group.querySelectorAll("a")) {
          const terms = [heading.en, heading.zh, link.dataset.en, link.dataset.zh, link.pathname];
          link.hidden = !terms.join(" ").toLowerCase().includes(query);
          if (!link.hidden) visible = true;
        }
        group.hidden = !visible;
        if (visible) found = true;
      }
      document.querySelector("#empty").hidden = found;
    };
  }

  const skill = document.querySelector("#skill");
  if (!skill) return;
  skill.hidden = false;
  const feedback = document.querySelector("#feedback");
  const command = document.querySelector("#command");
  let timer;
  skill.onclick = async () => {
    clearTimeout(timer);
    try {
      await navigator.clipboard.writeText(command.textContent);
      command.hidden = true;
      feedback.textContent = zh ? "已复制" : "Copied";
      timer = setTimeout(() => { feedback.textContent = ""; }, 2200);
    } catch {
      command.hidden = false;
      feedback.textContent = zh ? "请手动复制" : "Copy manually";
    }
  };

  const notice = document.querySelector(".alert");
  const trip = document.querySelector("#trip");
  const back = trip.querySelector(".close");
  const items = [...trip.querySelectorAll("input")];
  function updatePacking() {
    const count = items.filter(item => item.checked).length;
    trip.querySelector("output").value = count + " / " + items.length;
    trip.style.setProperty("--packed", count / items.length);
    trip.classList.toggle("ready", count === items.length);
  }
  trip.addEventListener("change", updatePacking);
  updatePacking();

  function showApp(open, focus) {
    notice.setAttribute("aria-expanded", String(open));
    trip.inert = !open;
    notice.inert = open;
    if (focus) (open ? back : notice).focus({preventScroll: true});
  }
  notice.onclick = event => showApp(true, event.detail === 0);
  back.onclick = event => showApp(false, event.detail === 0);
  trip.onkeydown = event => {
    if (event.key === "Escape") showApp(false, true);
  };
})();
