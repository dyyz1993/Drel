/**
 * Drel Web Preview SDK v1. Copy this file from a pinned Drel revision.
 * Host availability and supported presentations come from Drel's runtime.
 */
const protocolVersion = 1;

function host() {
  if (typeof window === "undefined" || window.top !== window) return null;
  const bridge = window.webkit?.messageHandlers?.DrelWebPreview;
  return typeof bridge?.postMessage === "function" ? bridge : null;
}

async function getCapabilities() {
  try {
    const result = await host()?.postMessage({ action: "capabilities" });
    if (result?.available === true && result.protocolVersion === protocolVersion) {
      return result;
    }
  } catch {
    // A WebKit renderer with no compatible host uses the web preview.
  }
  return { available: false, protocolVersion: null, presentations: [] };
}

async function open({ url, title = "", presentation = "sheet" }) {
  const bridge = host();
  if (!bridge) return { status: "unavailable" };
  if (typeof url !== "string" || !["sheet", "fullscreen"].includes(presentation)) {
    return { status: "blocked" };
  }
  const request = (action, sessionId) =>
    Promise.resolve().then(() => bridge.postMessage({ action, sessionId }))
      .then(result => {
        if (result?.status === "closed" || result?.status === "failed") return result;
        if (action === "ready" && result?.status === "ready" &&
            Number.isFinite(result.navigationMs) && result.navigationMs >= 0) return result;
        return { status: "indeterminate" };
      })
      .catch(() => ({ status: "indeterminate" }));
  try {
    const result = await bridge.postMessage({
      action: "open",
      protocolVersion,
      url,
      title: typeof title === "string" ? title : "",
      presentation,
    });
    if (["unavailable", "blocked", "busy", "gestureRequired"].includes(result?.status)) return result;
    if (result?.status !== "opened" || typeof result.sessionId !== "string" || !result.sessionId) {
      return { status: "indeterminate" };
    }
    const { sessionId } = result;
    return Object.freeze({
      status: "opened",
      ready: request("ready", sessionId),
      closed: request("closed", sessionId),
      close: () => request("close", sessionId),
    });
  } catch {
    // The host or parent document went away. The caller decides whether
    // opening a fresh grant as a web preview still makes sense.
    return { status: "indeterminate" };
  }
}

export const DrelWebPreview = Object.freeze({
  triggerAttribute: "data-drel-web-preview",
  getCapabilities,
  open,
});
