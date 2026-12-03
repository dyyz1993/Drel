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
  if (result.status === "opened") {
    const terminal = await result.closed;
    if (terminal.status !== "failed") return;
  }
  await openExistingIframe(); // Obtain another grant; the prior one may have been redeemed.
});
```

- `sheet` opens halfway and offers a native fullscreen action that expands the same WebView. `fullscreen` opens at full height directly.
- `open()` returns `unavailable`, `blocked`, `busy`, or `gestureRequired` before starting navigation, or a session `{ status: "opened", ready, closed, close() }`.
- `session.ready` resolves to `{ status: "ready", navigationMs }` on main document load completion, or a terminal status when the preview closes earlier. `navigationMs` starts when Drel accepts the preview request. It measures neither first paint nor the full time since tapping the file card.
- `session.closed` resolves after dismissal. `closed` is intentional, even if the user closes before loading completes. Failed navigation returns `failed` after dismissal. An unavailable channel may report `unavailable`. `session.close()` requests dismissal and resolves with the terminal status. When falling back, always request a fresh grant.
- The marked element must be tapped in the trusted top-level app document. A gesture authorizes one open for up to 10 seconds. The grant is passed through unchanged.
- The pilot is bound to the gateway-verified VOT app identity `app.vot.19930810.xyz` and source `https://vot.19930810.xyz:8443`. The destination must be a per-asset HTTPS host `p-<32 hex>.vot.19930810.xyz:8443` with a short-lived `/__grant?t=…` URL. Top-level navigation after opening is restricted to the same asset origin. The preview has its own ephemeral website data store and receives no Drel bridge.
