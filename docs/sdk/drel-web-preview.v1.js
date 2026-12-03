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
      .catch(() => ({ status: "unavailable" }));
  try {
    const result = await bridge.postMessage({
      action: "open",
      protocolVersion,
      url,
      title: typeof title === "string" ? title : "",
      presentation,
    });
    if (result?.status !== "opened") return result ?? { status: "unavailable" };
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
    return { status: "unavailable" };
  }
}

export const DrelWebPreview = Object.freeze({
  triggerAttribute: "data-drel-web-preview",
  getCapabilities,
  open,
});
