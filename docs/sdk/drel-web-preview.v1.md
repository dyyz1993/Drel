# Drel Web Preview SDK v1

Vendor [drel-web-preview.v1.js](drel-web-preview.v1.js) from a pinned Drel revision as a named ES module. Use the capability returned by the host. Existing Drel builds and standalone browsers report that it is unavailable.

```js
import { DrelWebPreview } from "./drel-web-preview.v1.js";

const capability = await DrelWebPreview.getCapabilities();
// { available, protocolVersion, presentations, hostVersion?, hostBuild? }

button.setAttribute(DrelWebPreview.triggerAttribute, "");
button.addEventListener("click", async () => {
  if (!capability.available) return openExistingIframe();
  const grant = await requestFreshPreviewGrant();
  const result = await DrelWebPreview.open({
    url: grant.url,
    title: grant.asset.name,
    presentation: "sheet",
  });
  if (result.status === "busy") return;
  if (result.status === "indeterminate") return showUnknownPreviewState();
  if (result.status === "opened") {
    const terminal = await result.closed;
    if (terminal.status === "closed") return;
    if (terminal.status !== "failed") return showUnknownPreviewState();
  }
  await openExistingIframe(); // Obtain another grant; the prior one may have been redeemed.
});
```

- `sheet` opens halfway and offers a native fullscreen action that expands the same WebView; the user can also drag the title bar up to expand (and drag it down from fullscreen to restore the sheet). `fullscreen` opens at full height directly. Neither presentation supports drag-to-dismiss; close with the native close button.
- `open()` returns `unavailable`, `blocked`, `busy`, or `gestureRequired` before starting navigation, or a session `{ status: "opened", ready, closed, close() }`. If the host reply is lost or malformed it returns `indeterminate`: native presentation may already have started, so do not automatically open an iframe or reuse the URL.
- `session.ready` resolves to `{ status: "ready", navigationMs }` on main document load completion, or a terminal status when the preview closes earlier. `navigationMs` starts when Drel accepts the preview request. It measures neither first paint nor the full time since tapping the file card.
- `session.closed` resolves after dismissal. `closed` is intentional, even if the user closes before loading completes. An initial navigation failure or a terminated WebView process returns `failed` after dismissal. Later navigation failures show a native message while preserving the session, with back and close available; they do not emit a terminal failure or trigger automatic fallback. A lost or malformed channel reply reports `indeterminate`; do not automatically open another preview when the original may still be visible. `session.close()` requests dismissal and resolves with the terminal status. When falling back after a confirmed failure, always request a fresh grant.
- The marked element must be tapped in the trusted top-level app document. A gesture authorizes one open for up to 10 seconds. The grant is passed through unchanged.
- The pilot is bound to the gateway-verified VOT app identity `app.vot.19930810.xyz` and source `https://vot.19930810.xyz:8443`. The destination must be a per-asset HTTPS host `p-<32 hex>.vot.19930810.xyz:8443` with a short-lived `/__grant?t=…` URL. Navigation of the main frame and child frames is restricted to the same asset origin; cross-origin and `about:blank` or `srcdoc` frame navigation may not work. The preview has its own ephemeral website data store and receives no Drel bridge.
- The previewed page runs in an isolated configuration and gets **no native channel at all**: not `fullscreen`, not any other action — no bridge script and no message handler. Sheet or fullscreen is the parent page's choice in `open({ presentation })`; the user switches with the panel's own title bar and buttons. Giving the previewed page any native entry point, even one limited to `fullscreen`, would change a boundary the product owner set on purpose and needs their decision first.
