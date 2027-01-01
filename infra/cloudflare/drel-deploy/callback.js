// Inserted into the nonce-protected callback document, without analytics or
// third-party scripts. No OAuth token or deployment secret goes into a URL.
export const callbackScript = String.raw`
const params=new URLSearchParams(location.search);
history.replaceState(null,"","/deploy/callback");
const title=find("#title");
const loading=find("#loading");
const failures={
  authorization:"授权未完成或已过期，请重新授权。",
  session:"授权已过期，请在原浏览器重新开始。",
  accounts:"请只授权一个 Cloudflare 账户，再试一次。",
  permissions:"当前授权缺少部署权限，请检查账户角色或使用手动部署。",
  subdomain:"无法读取 workers.dev 地址，请先在 Cloudflare 启用 Workers。",
  register:"请在 Cloudflare 的 Workers 设置中开通 workers.dev 地址后重试。",
  upload:"上传未确认。请先在 Cloudflare 中查看 Worker 列表，再检查权限与配额。",
  enable:"Worker 已创建，请在 Cloudflare 中启用它的 workers.dev 路由，并保存下方配对密钥。",
  network:"无法确认部署结果。请在 Cloudflare 中检查 Worker 列表，避免重复创建。"
};
function showFailure(error){
  title.textContent=base?"请检查网关地址":"未完成自动部署";
  info.textContent=Object.hasOwn(failures,error.message)?failures[error.message]:failures.network;
  if(base){
    retry.textContent="重新检查网关";
    retry.hidden=false;
  }
  loading.hidden=true;
  find("#cancel").hidden=false;
}
async function setup(){
  info.textContent="正在确认授权并部署私有网关，请保持页面打开。";
  try{
    if(!params.has("code") || params.has("error")) throw Error("authorization");
    const response=await fetch("/deploy/finish",{
      method:"POST",redirect:"error",headers:{"content-type":"application/json"},
      body:JSON.stringify({code:params.get("code"),state:params.get("state")})
    });
    const result=await response.json();
    find("#revoke").hidden=!result.revokeFailed;
    if(/^[\w-]{43}$/.test(result.secret) && result.deployment && /^https:\/\/drel-[a-f0-9]{22}\.[a-z0-9-]+\.workers\.dev$/.test(result.origin)){
      base=result.origin;
      find("#host").textContent=base;
      find("#backup").hidden=false;
      find("#owner").value=result.secret;
      // Retries only revisit this Worker, never the OAuth exchange or upload.
      retry.onclick=()=>checkGateway(result);
    }
    if(!response.ok || !base) throw Error(result.error || "network");
    await checkGateway(result);
  }catch(e){showFailure(e)}
}
async function checkGateway(result){
  retry.hidden=true;
  loading.hidden=false;
  try{
    title.textContent="网关已创建";
    info.textContent="正在等待 Cloudflare 启用地址并验证服务…";
    for(let attempt=0;attempt<12;attempt++){
      try{
        const health=await fetch(base+"/health",{credentials:"omit",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(4000)});
        const data=await health.json();
        if(health.ok && data.status==="ok" && data.deployment===result.deployment){
          await createCode(result.secret);
          return;
        }
      }catch{}
      await new Promise(resolve=>setTimeout(resolve,2000));
    }
    throw Error("enable");
  }catch(e){
    showFailure(e);
  }finally{
    loading.hidden=true;
    find("#cancel").hidden=false;
  }
}
setup();
`;
