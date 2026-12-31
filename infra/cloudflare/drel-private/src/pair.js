export function pairingPage(setup = "", viaRelay = false) {
  // The sequence diagram: the callback page is served by drel.app and uses the
  // site asset; the Worker's own page uses the copy the Worker carries, so it
  // loads nothing from drel.app. A gateway deployed without that module drops
  // the figure (the page script's onerror) instead of showing a broken image.
  const flowSrc = setup ? "https://drel.app/assets/diagrams/key-trust-sequence.svg" : "/sequence.svg";
  const flow = `<details id="flow"><summary>数据怎么流</summary>
<a href="${flowSrc}" target="_blank" rel="noopener"><img src="${flowSrc}" alt="时序图：手机和你自己的 Worker 配对；Worker 每小时向 Drel 取一次 APNs 令牌；消息由 Worker 加密后直达 Apple；离线应用也存在你的 Worker 里。" style="width:100%;height:auto"></a>
<small>消息只经过你自己的 Worker 和 Apple。Drel 官方服务每小时只发放一个 APNs 令牌，不接触消息、收件人和设备令牌。点图可打开原尺寸。</small></details>`;
  const nonce = crypto.randomUUID();
  return new Response(`<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>配对 iPhone · Drel</title>
<style>
*{box-sizing:border-box}body{font:16px/1.65 system-ui,sans-serif;color:#111525;background:#f7f8fc;margin:0}
main{margin:3vh auto;width:min(100%,520px);padding:22px}b{color:#4355c9}
h1{font-size:32px;line-height:1.25;letter-spacing:-.03em;margin:20px 0 8px}
p{color:#535c73;margin:12px 0 20px}button,input,a,textarea{display:block;border:1px solid #c5d2e3;border-radius:14px;padding:12px;width:100%;font:inherit}
button,a{background:#3559d6;color:white;cursor:pointer;text-align:center;text-decoration:none;margin:12px 0;font-weight:600}
[hidden]{display:none!important}button:disabled{opacity:.6}input,textarea{margin-top:8px}
small{color:#505a73}img{width:min(100%,266px);display:block;margin:12px auto;border-radius:16px;border:1px solid #dde2f1}
#flow a{display:block;width:auto;margin:0;padding:0;background:none;border:0;border-radius:0;cursor:zoom-in;color:inherit;font-weight:400}#flow img{width:100%;margin:0;border:0;border-radius:10px}
textarea,output,code{font:13px/1.5 ui-monospace,monospace;overflow-wrap:anywhere}
output{display:block;margin-top:6px;color:#505a73}summary{cursor:pointer;color:#3953ba}
details{margin:16px 0}#info{font-size:14px}#cancel{background:transparent;color:#3953ba;border:none}
#sample{padding:20px;background:white;border:1px solid #dfe4ef;border-radius:20px;box-shadow:0 6px 22px #23408f09}
#sample strong{display:block;font-size:21px;letter-spacing:-.02em}
#sample p{font-size:15px;margin:8px 0 16px}
#sample button{margin:0}#sample-result:not(:empty){display:block;margin-top:12px;color:#334881}
#paired details{border-bottom:1px solid #d6ddea;padding-bottom:14px}#paired summary{font-weight:550}
#host{line-break:anywhere}#scan{background:white;border-radius:20px;padding:1px 18px 4px;border:1px solid #dfe4ef}
#scan p{font-size:15px}#scan small{display:block}textarea{background:white;color:#263047}
@media(max-width:400px){main{margin:0 auto;padding:20px}h1{font-size:28px}}
#loading{height:4px;border-radius:4px;background:#dce4fb;overflow:hidden}
#loading:after{content:"";display:block;height:100%;width:40%;background:#3559d6;animation:progress 1.4s ease-in-out infinite alternate}
@keyframes progress{to{transform:translateX(150%)}}
@media(prefers-reduced-motion:reduce){#loading:after{animation:none}}
#revoke{color:#a43825}
</style>
<main><b>Drel / 私有推送与离线应用</b><output id="host"></output>
<h1 id="title">${setup ? "正在部署" : "配对 iPhone"}</h1>
${setup ? `<div id="loading"></div><p hidden id="revoke">Cloudflare 未确认撤销授权，请前往账户设置检查并撤销 Drel 授权。</p>
${flow}
<details hidden id="backup"><summary>保存网关配对密钥</summary>
<small>请使用密码管理器保存此密钥。以后可在上方 Worker 地址重新生成配对码。不要分享或放进 MCP 客户端。</small>
<textarea readonly rows="2" aria-label="配对密钥" id="owner"></textarea></details>` : ""}
<form ${setup ? "hidden" : ""}>
<p>核对上方域名，输入部署时设置的配对密钥。配对后，设备令牌和公钥${viaRelay ? "将注册到 Drel 官方加密转发服务" : "只保存在这个 Worker 里；通知由它加密后直达 Apple，Drel 官方服务不接触消息"}。</p>
<label>配对密钥 · PAIRING_SECRET<input type="password" autocomplete="off" required minlength="32" maxlength="128"></label>
<button>生成一次性配对码</button>
</form>
${setup ? "" : flow}
<section hidden id="scan">
<p>在 Drel 打开「设置 → 推送通道 → 添加或管理自定义通道 → 扫描配置码」。</p>
<img alt="仅供本人用 Drel 扫描的配对二维码">
<a>在这台 iPhone 上打开 Drel</a>
<small>同一台手机上打开链接会复制配置码，请在自定义通道中点「粘贴服务器地址或配置码」。</small>
<details><summary>手动复制配置码</summary><textarea readonly rows="4" aria-label="一次性配置码"></textarea></details>
</section>
<p role="status" id="info"></p>
<button hidden id="retry">重新检查网关</button>
<section hidden id="paired">
<div id="sample">
<strong>试试离线应用「出发清单」</strong>
<p>无需配置 AI 助手。示例会占用私有网关的一个应用名额。收到通知后，在 iPhone 上确认安装。</p>
<button id="publish">发布示例并发送通知</button>
<small id="sample-result" role="status"></small>
</div>
<p>请在关闭本页前保存所需配置。若手机只导入了推送，请更新 Drel 后重新配对。</p>
<details><summary>连接 AI 助手 · MCP 发布配置</summary>
<p>将下面的 Streamable HTTP 配置添加到可信的 MCP 客户端，调用 publish_offline_app 即可发布。手机轻点通知并确认安装后可离线使用。</p>
<small>发布令牌可以更新本机的私有应用并发送安装通知。不要发到聊天或截图中。重新配对会使本机旧令牌失效。</small>
<textarea readonly rows="8" aria-label="MCP 发布配置" id="publisher"></textarea>
<button id="copy-mcp">复制 MCP 配置</button></details>
<details><summary>私有接口地址</summary><textarea readonly rows="6" aria-label="私有接口地址" id="endpoints"></textarea></details>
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
// A gateway deployed without the embedded diagram must not show a broken image.
find("#flow img").onerror=()=>find("#flow").remove();
let base=${setup ? '""' : "location.origin"};
find("#host").textContent=base;
find("#cancel").onclick=()=>${setup ? 'location.replace("/self-hosted/#cloudflare")' : "location.reload()"};
function clearCode(){
  scan.hidden=true;
  scan.querySelector("img").removeAttribute("src");
  scan.querySelector("a").removeAttribute("href");
  find("#scan textarea").value="";
}
const retry=find("#retry");
function recover(){
  if(retry.onclick){
    retry.textContent="重新生成配对码";
    retry.hidden=false;
  }else{
    form.hidden=false;
  }
}
function expire(){
  clearCode();
  find("#title").textContent="配对码已失效";
  info.textContent="请在当前网关重新生成配对码，无需再次部署。";
  recover();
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
async function publishSample(publisher){
  const button=find("#publish");
  const result=find("#sample-result");
  button.disabled=true;
  result.textContent="正在发布到私有网关…";
  try{
    const response=await fetch(base+"/self-hosted/sample",{
      method:"POST",credentials:"omit",redirect:"error",signal:AbortSignal.timeout(20000),
      headers:{Authorization:"Bearer "+publisher}
    });
    if(response.status===401){
      result.textContent="发布授权已失效。请先在原网关重新配对。";
      return;
    }
    if(!response.ok) throw Error();
    const reply=(await response.json()).result;
    if(reply?.isError){
      result.textContent="示例未发布，请检查应用名额或同名版本。已有应用不会被覆盖。";
      return;
    }
    const app=reply?.structuredContent;
    if(app?.published!==true) throw Error();
    if(app.notification==="accepted"){
      button.textContent="示例已发布";
      result.textContent="APNs 已接受通知。请在 iPhone 轻点通知，确认安装后断网打开「出发清单」。";
      return;
    }
    result.textContent="应用已保存，通知未确认。可重发通知，不会新增应用。";
    button.textContent="重发安装通知";
  }catch{
    result.textContent="无法确认发布结果。请先查看手机通知，重试可能再次发送通知。";
    button.textContent="重试发布";
  }
  button.disabled=false;
}
function connected(ticket){
  clearCode();
  find("#title").textContent="iPhone 已配对";
  info.textContent=${JSON.stringify(viaRelay ? "已通过官方加密转发服务注册。" : "已在本 Worker 注册，通知直达 Apple。")};
  find("#endpoints").value=["/push","/api/v1/events/pull","/api/v1/events/wait"]
    .map(path=>base+path).join("\\n");
  find("#token").value=ticket.waitToken;
  find("#publisher").value=JSON.stringify({mcpServers:{"drel-private":{
    type:"http",url:base+"/mcp",headers:{Authorization:"Bearer "+ticket.publishToken}
  }}},null,2);
  find("#publish").onclick=()=>publishSample(ticket.publishToken);
  paired.hidden=false;
}
async function watch(ticket, delay=2000){
  const remaining=Date.parse(ticket.expiresAt)-Date.now();
  // Check the server once after a suspended tab resumes. A successful
  // registration consumes the ticket but the publisher can still be active.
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
  if(remaining<=0) return expire();
  setTimeout(()=>watch(ticket,Math.min(10000,delay+1000)), Math.min(remaining,delay));
}
form.onsubmit=e=>{
  e.preventDefault();
  createCode(form.querySelector("input").value);
};
async function createCode(secret){
  const button=form.querySelector("button");
  button.disabled=true;
  info.textContent="正在生成…";
  try{
    const r=await fetch(base+"/self-hosted/pairings",{
      method:"POST",credentials:"omit",headers:{Authorization:"Bearer "+secret},redirect:"error",
      signal:AbortSignal.timeout(12000)
    });
    if(!r.ok)throw Error(r.status===401?"配对密钥不正确，请重新输入。":"请检查 Worker 的 PAIRING_SECRET 配置。");
    const ticket=await r.json();
    const link=new URL(ticket.configurationURL);
    if(link.protocol!=="drel:" || link.host!=="self-hosted-push" || link.searchParams.get("server")!==base)throw Error("网关地址不匹配。");
    const code=qrcode(0,"M");code.addData(ticket.configurationURL);code.make();
    scan.querySelector("img").src=code.createDataURL(5);
    scan.querySelector("a").href=ticket.configurationURL;
    find("#scan textarea").value=ticket.configurationURL;
    form.hidden=true;
    find("#title").textContent="用 Drel 扫码";
    scan.hidden=false;
    find("#cancel").hidden=false;
    watch(ticket);
  }catch(err){
    clearCode();
    find("#title").textContent="未能生成配对码";
    info.textContent=err.message+" 请在当前网关重试。";
    recover();
  }
  finally{form.reset();button.disabled=false}
}
${setup}
</script></html>`, { headers: {
    "content-type": "text/html; charset=utf-8", "cache-control": "no-store",
    "referrer-policy": "no-referrer",
    "content-security-policy": `default-src 'none'; img-src data: 'self'${setup ? " https://drel.app" : ""}; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; connect-src 'self'${setup ? ' https://*.workers.dev' : ''}; base-uri 'none'; frame-ancestors 'none'; form-action 'none'`
  } });
}
