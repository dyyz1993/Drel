import snapshot from "../../build/drel-deploy/snapshot.json";
import { callbackScript } from "../../infra/cloudflare/drel-deploy/callback.js";
import { deploy } from "../../infra/cloudflare/drel-deploy/provision.js";
import { pairingPage } from "../../infra/cloudflare/drel-private/src/pair.js";

export function onRequest({ request, env }) {
  return deploy(request, env, snapshot, () => pairingPage(callbackScript));
}
