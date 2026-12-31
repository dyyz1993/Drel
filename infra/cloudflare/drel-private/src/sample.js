// A fixed v1 release. Keep the exact file bytes stable so retries can resend
// the install notification without replacing a user's later version.
export const sampleApp = {
  slug: "drel-trail",
  version: 1,
  name: "出发清单",
  files: [{ path: "index.html", content: `<!doctype html>
<html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<title>出发清单</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#f6f7ef;color:#193b34;font:16px/1.5 system-ui,sans-serif}
main{margin:auto;max-width:480px;padding:calc(18px + env(safe-area-inset-top)) 22px calc(20px + env(safe-area-inset-bottom))}
header{position:relative;border-radius:24px;overflow:hidden;background:#ffe8c2;padding:21px 22px 0}
svg{display:block;width:calc(100% + 44px);margin:-14px -22px 0}small{font-size:12px;font-weight:700;letter-spacing:.12em}
h1{font-size:32px;letter-spacing:-.03em;margin:5px 0 0}section{display:flex;align-items:center;justify-content:space-between;margin-top:24px}
b,output{font-weight:650}output{color:#285b4b;font-variant-numeric:tabular-nums}
progress{appearance:none;width:100%;height:7px;border:none;border-radius:7px;background:#dce6d9;margin:12px 0 14px;display:block;overflow:hidden}
progress::-webkit-progress-bar{background:#dce6d9}progress::-webkit-progress-value{background:#307660;border-radius:7px}
label{cursor:pointer;display:flex;align-items:center;gap:14px;min-height:60px;padding:12px 15px;border-radius:16px;background:#fff;margin:8px 0}
input{width:23px;height:23px;accent-color:#2c705c;margin:0}input:checked+span{text-decoration:line-through;color:#567269}
footer{font-size:13px;color:#50685e;text-align:center;margin-top:22px}button{color:#26584b;border:none;background:none;font:600 15px system-ui;cursor:pointer;display:block;margin:auto;padding:12px 18px}
</style>
<main>
<header>
<small>DREL &nbsp; / &nbsp; 离线示例</small>
<h1>出发清单</h1>
<svg viewBox="0 0 360 134" aria-hidden="true">
<circle fill="#fb974e" cx="266" cy="45" r="37"/>
<path fill="#c1caa1" d="M0 48 43 66 90 41 173 89 243 49 273 66 318 33 360 58V134H0Z"/>
<path fill="#659679" d="M0 39Q90 58 168 101Q261 53 360 67V134H0Z"/>
<path fill="#245848" d="M0 77 Q62 71 160 113 Q320 120 360 89V134H0Z"/>
<path fill="#ffda9d" d="M260 72Q169 93 241 99Q326 109 224 134H157Q319 108 232 105Q150 94 260 72"/>
<path stroke="#37514a" stroke-width="2" fill="none" stroke-linecap="round" d="M170 32q6 0 10 5 3-6 10-7M191 18q4 0 7 4 3-5 8-5"/>
</svg>
</header>
<section><b id="message">行前准备</b><output>0 / 4</output></section>
<progress max="4" value="0" aria-label="准备进度"></progress>
<label><input type="checkbox"><span>带上水和能量棒</span></label>
<label><input type="checkbox"><span>下载离线地图</span></label>
<label><input type="checkbox"><span>检查雨衣和头灯</span></label>
<label><input type="checkbox"><span>告诉朋友返程时间</span></label>
<footer>断网也能勾选，进度仅在本页保留。<button>重新开始</button></footer>
</main>
<script>
const boxes = document.querySelectorAll("input");
function update() {
  const count = document.querySelectorAll("input:checked").length;
  document.querySelector("progress").value = count;
  document.querySelector("output").value = count + " / " + boxes.length;
  document.querySelector("#message").textContent = count === boxes.length ? "准备好了，出发！" : "行前准备";
}
document.addEventListener("change", update);
document.querySelector("button").onclick = () => {
  for (const box of boxes) box.checked = false;
  update();
};
update();
</script></html>` }]
};
