export function pairingPage(setup = "") {
  const nonce = crypto.randomUUID();
  return new Response(`<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>配对 iPhone · Drel</title>
<style>
*{box-sizing:border-box}body{font:16px/1.65 system-ui,sans-serif;color:#111525;background:#f7f8fc;margin:0}
main{margin:6vh auto;width:min(100%,500px);padding:24px}b{color:#4355c9}
h1{font-size:32px;line-height:1.25;letter-spacing:-.03em;margin:20px 0 8px}
p{color:#535c73;margin:12px 0 20px}button,input,a,textarea{display:block;border:1px solid #c5d2e3;border-radius:14px;padding:12px;width:100%;font:inherit}
button,a{background:#3559d6;color:white;cursor:pointer;text-align:center;text-decoration:none;margin:12px 0;font-weight:600}
[hidden]{display:none!important}button:disabled{opacity:.6}input,textarea{margin-top:8px}
small{color:#505a73}img{width:min(100%,266px);display:block;margin:12px auto;border-radius:16px;border:1px solid #dde2f1}
textarea,output,code{font:14px/1.5 ui-monospace,monospace;overflow-wrap:anywhere}
output{display:block;margin-top:6px;color:#505a73}summary{cursor:pointer;color:#3953ba}
details{margin:16px 0}#info{font-size:14px}#cancel{background:transparent;color:#3953ba;border:none}
#paired{padding:16px;background:white;border:1px solid #dfe4ef;border-radius:16px}
#loading{height:4px;border-radius:4px;background:#dce4fb;overflow:hidden}
#loading:after{content:"";display:block;height:100%;width:40%;background:#3559d6;animation:progress 1.4s ease-in-out infinite alternate}
@keyframes progress{to{transform:translateX(150%)}}
@media(prefers-reduced-motion:reduce){#loading:after{animation:none}}
#revoke{color:#a43825}
</style>
<main><b>Drel / 私有推送与离线应用</b><output id="host"></output>
<h1 id="title">${setup ? "正在部署" : "配对 iPhone"}</h1>
${setup ? `<div id="loading"></div><p hidden id="revoke">Cloudflare 未确认撤销授权，请前往账户设置检查并撤销 Drel 授权。</p>
<details hidden id="backup"><summary>保存网关配对密钥</summary>
<small>请使用密码管理器保存此密钥。以后可在上方 Worker 地址重新生成配对码。不要分享或放进 MCP 客户端。</small>
<textarea readonly rows="2" aria-label="配对密钥" id="owner"></textarea></details>` : ""}
<form ${setup ? "hidden" : ""}>
<p>核对上方域名，输入部署时设置的配对密钥。配对后，设备令牌和公钥将注册到 Drel 官方加密转发服务。</p>
<label>配对密钥 · PAIRING_SECRET<input type="password" autocomplete="off" required minlength="32" maxlength="128"></label>
<button>生成一次性配对码</button>
</form>
<section hidden id="scan">
<p>在 Drel 打开「设置 → 推送通道 → 添加或管理自定义通道 → 扫描配置码」。</p>
<img alt="仅供本人用 Drel 扫描的配对二维码">
<a>在这台 iPhone 上打开 Drel</a>
<small>同一台手机上打开链接会复制配置码，请在自定义通道中点「粘贴服务器地址或配置码」。</small>
<details><summary>手动复制配置码</summary><textarea readonly rows="4" aria-label="一次性配置码"></textarea></details>
</section>
<p role="status" id="info"></p>
<section hidden id="paired">
<strong>私有 API 已就绪</strong>
<p>新版 Drel 会同时导入推送和应用网关。若未看到网关确认，请更新 App 后重新配对。请在关页前保存以下配置。</p>
<details><summary>连接 AI 助手 · MCP 发布配置</summary>
<p>将下面的 Streamable HTTP 配置添加到可信的 MCP 客户端，调用 publish_offline_app 即可发布。手机轻点通知并确认安装后可离线使用。</p>
<small>发布令牌可以更新本机的私有应用并发送安装通知。不要发到聊天或截图中。重新配对会使本机旧令牌失效。</small>
<textarea readonly rows="8" aria-label="MCP 发布配置" id="publisher"></textarea>
<button id="copy-mcp">复制 MCP 配置</button></details>
<label>私有接口地址<textarea readonly rows="6" id="endpoints"></textarea></label>
<details><summary>查看事件令牌</summary>
<small>仅授权拉取和等待投递状态。关闭本页后无法再次查看，请勿分享截图。</small>
<textarea readonly rows="2" aria-label="事件令牌" id="token"></textarea></details>
</section>
<button id="cancel" hidden>${setup ? "返回部署指南" : "返回配对首页"}</button>
</main>
<script src="${setup ? "/deploy/qr.js" : "/qr.js"}" nonce="${nonce}"></script>
<script nonce="${nonce}">
const find=selector=>document.querySelector(selector);
const form=find("form"), info=find("#info"), scan=find("#scan"), paired=find("#paired");
let base=${setup ? '""' : "location.origin"};
find("#host").textContent=base;
find("#cancel").onclick=()=>${setup ? 'location.replace("/self-hosted/#cloudflare")' : "location.reload()"};
function clearCode(){
  scan.hidden=true;
  find("img").removeAttribute("src");
  find("a").removeAttribute("href");
  find("#scan textarea").value="";
}
function expire(){
  clearCode();
  find("#title").textContent="配对码已失效";
  info.textContent="请返回首页生成新配对码。";
}
find("#copy-mcp").onclick=async ()=>{
  const field=find("#publisher");
  try{
    await navigator.clipboard.writeText(field.value);
    info.textContent="已复制，请只粘贴到可信客户端的配置中。";
  }catch{
    field.select();info.textContent="已选中，请手动复制。";
  }
};
function connected(ticket){
  clearCode();
  find("#title").textContent="iPhone 已配对";
  info.textContent="已通过官方加密转发服务注册。";
  find("#endpoints").value=["/push","/api/v1/events/pull","/api/v1/events/wait"]
    .map(path=>base+path).join("\\n");
  find("#token").value=ticket.waitToken;
  find("#publisher").value=JSON.stringify({mcpServers:{"drel-private":{
    type:"http",url:base+"/mcp",headers:{Authorization:"Bearer "+ticket.publishToken}
  }}},null,2);
  paired.hidden=false;
}
async function watch(ticket, delay=2000){
  const remaining=Date.parse(ticket.expiresAt)-Date.now();
  if(remaining<=0) return expire();
  info.textContent="等待扫码 · 配对码在 "+new Date(ticket.expiresAt).toLocaleTimeString()+" 失效";
  try{
    const r=await fetch(base+"/self-hosted/pairing-status",{
      method:"POST",credentials:"omit",headers:{Authorization:"Bearer "+ticket.waitToken},redirect:"error",
      signal:AbortSignal.timeout(8000)
    });
    if(r.status===410) return expire();
    if(!r.ok) throw Error();
    if((await r.json()).status==="paired") return connected(ticket);
  }catch{
    info.textContent="正在重试连接，请保持此页面打开。";
  }
  setTimeout(()=>watch(ticket,Math.min(10000,delay+1000)), Math.min(remaining,delay));
}
form.onsubmit=async e=>{
  e.preventDefault();
  const button=form.querySelector("button");
  button.disabled=true;
  info.textContent="正在生成…";
  try{
    const r=await fetch(base+"/self-hosted/pairings",{
      method:"POST",credentials:"omit",headers:{Authorization:"Bearer "+form.querySelector("input").value},redirect:"error"
    });
    if(!r.ok)throw Error(r.status===401?"配对密钥不正确，请重新输入。":"请检查 Worker 的 PAIRING_SECRET 配置。");
    const ticket=await r.json();
    const link=new URL(ticket.configurationURL);
    if(link.protocol!=="drel:" || link.host!=="self-hosted-push" || link.searchParams.get("server")!==base)throw Error("网关地址不匹配。");
    const code=qrcode(0,"M");code.addData(ticket.configurationURL);code.make();
    find("img").src=code.createDataURL(5);
    find("a").href=ticket.configurationURL;
    find("#scan textarea").value=ticket.configurationURL;
    form.hidden=true;
    find("#title").textContent="用 Drel 扫码";
    scan.hidden=false;
    find("#cancel").hidden=false;
    watch(ticket);
  }catch(err){info.textContent=err.message+" 请在网关地址重新生成配对码。"}
  finally{form.reset();button.disabled=false}
};
${setup}
</script></html>`, { headers: {
    "content-type": "text/html; charset=utf-8", "cache-control": "no-store",
    "referrer-policy": "no-referrer",
    "content-security-policy": `default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; connect-src 'self'${setup ? ' https://*.workers.dev' : ''}; base-uri 'none'; frame-ancestors 'none'; form-action 'none'`
  } });
}
