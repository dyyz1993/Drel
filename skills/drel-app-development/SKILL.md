---
name: drel-app-development
description: Build a web app that runs in Drel — an iOS container for HTML apps and a Bark-compatible push client — and self-host Drel's own services. Use when a developer wants to ship a web app inside Drel, make it work offline, send a notification from a script or an AI agent (MCP), route a push into a specific screen, call a declared native action, or run a private push relay, a private gateway, or both on their own infrastructure. Covers the app manifest, the signed gateway manifest, strong offline packages, push routes, graceful fallback when the native bridge is absent, and the three self-hosting options.
---

# Drel App Development

Build a **normal, standards-compatible web app first**. A Drel app is not a
proprietary format: any browser must still be able to load it. Use Drel-specific
metadata only for the opt-in, verified offline-installation path.

## Compatibility contract

| Item | Current public contract |
| --- | --- |
| Skill | `1.4.1` |
| Drel app | `1.5.x` |
| Offline package | `1` |
| Container protocol | `1` |
| Native actions | [Bridge reference](https://drel.app/docs/bridge/) and Manifest v2 |

## Choose the smallest applicable path

- **A normal web destination** — use HTTPS and ordinary web APIs. A push may
  open it. Nothing else to build.
- **A named Drel application** — add a standard Web App Manifest and have an
  operator sign a parent Drel manifest. Read
  [web app manifest](references/web-app-manifest.md).
- **A durable offline app** — additionally publish the verified resource
  manifest and the `drel_offline` declaration. Read
  [offline packages](references/offline-packages.md) before generating files.
- **A notification** — the address copied from Drel already carries the
  device key: `POST` it a form or JSON body, or give an AI agent the MCP
  address. Read [push and testing](references/push-and-testing.md).
- **A push into an app route** — send a supported `appId + route + params`
  message. Read [push and testing](references/push-and-testing.md).
- **A native action** — declare it in the signed manifest, then call it behind
  a fallback. See the action contract below.
- **A self-hosted deployment** — the user wants to run the push relay, the
  gateway, or both on their own infrastructure. Read
  [self-hosting](references/self-hosting.md) and pick the option first.

## The app is independent of the push service

This is the single most common misunderstanding. Say it out loud to the
developer:

- The app is a **web page on any static host**. It needs no server of its own.
- The **push service** only delivers a wake-up (a URL, or `appId + route`). It
  is never required for the app to work.
- The **gateway** signs app manifests. It is needed only for app-center
  identity, offline packages and native actions.
- A gateway and a push relay **may share one host, domain and certificate, or
  run entirely apart**. Both shapes are supported.

Never tell a developer they need a push server to ship an app.

## When the user asks about private deployment

Self-hosting is a separate decision from writing the app, and it splits into
three options. **Ask which one they mean before producing any commands** —
the wrong option wastes an hour and produces a broken deployment.

| They want | Option | Deploy |
| --- | --- | --- |
| Their own push address, hosted apps still fine | **A** | Go relay only |
| A private app market for registered apps and offline packages | **B** | Go gateway |
| Both | **C** | One Go server or separate Go services |

The Go service in `Server/native/` can run the gateway, the push relay or
both. A gateway alone needs a signing key for its catalog and no APNs key.
Keep the offline resources on a static HTTPS origin trusted by the gateway.

Read [self-hosting](references/self-hosting.md) for the commands, the
environment variables, the pairing flow, and the APNs authority boundary. Do
not improvise the deployment steps — in particular, do not imply that a stock
Drel install can hand its APNs key to someone else's deployment, because it
cannot, and a relay without a valid signer must fail closed.

## Non-negotiable boundaries

1. **Write the fallback first.** Every native call must be behind a
   `typeof window.BarkBridge?.callNative === 'function'` check with a working
   non-native path. A page that breaks without the bridge is not a valid Drel
   app.
2. **A push supplies navigation data, not authority.** It must never approve an
   action, grant permission, install a package, update a package, or create an
   app without a foreground user action.
3. **A Web App Manifest does not make an app offline.** Never describe Service
   Worker or WebKit cache as Drel's durable offline mode.
4. **Treat query parameters, `DrelRuntime` and the User-Agent as hints for
   layout and compatibility only.** They are not authentication or
   authorization.
5. **Keep access tokens, one-time codes and device push addresses out of
   `start_url`, screenshots, fixtures, logs, and generated documentation.**

## Declared native actions (Manifest v2)

Check the [Bridge catalog](https://drel.app/docs/bridge/catalog.json) for
build requirements, parameters, examples and response fields. The catalog
mirrors the app's SDK Lab. Declare each controlled action in the signed
manifest with an exact origin, a unique `purposeId`, a human-readable
`purpose` and a scope.

<!-- bridge-actions:start -->
| Action | Scope | Behaviour |
| --- | --- | --- |
| `haptic` | `appSession` | Give a short tactile response to a tap, such as saving a favorite. |
| `vibrate` | `appSession` | Trigger a short vibration on a physical iPhone. |
| `share` | `appSession` | Open the iOS share sheet with a message and a link. The user chooses the destination. |
| `fullscreen` | `appSession` | Hide or restore the host toolbar for the current web page. The host keeps an exit control. |
| `clipboard` | `always` | Read or write text on the system clipboard with the user's consent. |
| `getLocation` | `always` | Request the current position with a specified accuracy. |
| `addToHomeScreen` | `appSession` | Add a registered web app to the user's app center in Drel. |
| `sensors` | `always` | Subscribe to gyroscope or accelerometer samples in the foreground. |
| `audioLevel` | `always` | Read a normalized microphone level between 0 and 1. No raw audio or recording is returned. |
<!-- bridge-actions:end -->

Use `getLocation` for new calls. Older manifests can use the `location`
alias. Query `getCapabilities` on compatible hosts and handle failures
from the actual call.

Declaration shape:

```json
{
  "action": "clipboard",
  "origins": ["https://app.example.com"],
  "purposeId": "paste-order-number",
  "purpose": "把订单号粘贴到表单里",
  "scope": "always"
}
```

Rules: `purposeId` is unique per app (a grant is bound to it); `origins` must
be a non-empty subset of `allowedOrigins`; grant actions use `always`, others
use `appSession`; a declaration is an allowlist, **not** user consent.

The host gates media selection, screen capture and Bluetooth separately.
Check the targeted build and capability before using them. `audioLevel`
reports a normalized level only. Never assume access to raw audio, arbitrary
files or generic device control.

### Preconditions

<!-- lab-preconditions:start generated by tools/build-drel-lab-preconditions.py; do not edit -->
> [!WARNING]
> **Preconditions.** Each action below only runs when what the table lists is true first. A call that fails one of them is rejected before the handler runs.
>
> | Action | Preconditions |
> | --- | --- |
> | `haptic` | Physical device (not the simulator) · User tap · Declared in the signed manifest |
> | `vibrate` | Physical device (not the simulator) · User tap · Declared in the signed manifest |
> | `share` | User tap · Declared in the signed manifest |
> | `fullscreen` | Affects the Drel web container only · Demo path inside the SDK Lab · User tap · Declared in the signed manifest |
> | `clipboard` | User tap · Declared in the signed manifest + Drel consent |
> | `getLocation` | iOS permission: Location · Simulator: set a location first · User tap · Declared in the signed manifest + Drel consent |
> | `addToHomeScreen` | Registered app on the device · Demo path inside the SDK Lab · User tap · Declared in the signed manifest |
> | `sensors` | Physical device (not the simulator) · User tap · Declared in the signed manifest + Drel consent |
> | `audioLevel` | iOS permission: Microphone · Foreground only · User tap · Declared in the signed manifest + Drel consent · Drel ≥ 1.5.2 (138) |
>
> The table covers the declared native actions this skill documents. The same list for all SDK Lab interfaces, with the full notes, is in `interfaces` at https://drel.app/skills.json and at https://drel.app/docs/zh/#lab-preconditions.
<!-- lab-preconditions:end -->

### Calling an action

```js
const bridgeAvailable = typeof window.BarkBridge?.callNative === 'function';

if (!bridgeAvailable) {
  showManualPasteHint();
} else {
  try {
    const result = await window.BarkBridge.callNative('clipboard', { action: 'read' });
    if (result?.success) {
      input.value = result.data.text;
    } else {
      showManualPasteHint();
    }
  } catch {
    showManualPasteHint();
  }
}
```

### Runtime detection

```js
const runtime = window.DrelRuntime;
const isInstalledOffline = runtime?.isOfflinePackage === true;
const bridgeVersion = Number(runtime?.bridgeVersion ?? 0);
```

Feature-detect. Never sniff the user agent. The app version is not an
authorization level.

## Working procedure

1. Define a stable `appId`, an HTTPS origin, a scoped start route, and an
   ordinary Web App Manifest. Remove credentials and temporary query parameters
   from the start route. `start_url` and `scope` must not carry a query string.
2. Add safe-area insets and `prefers-color-scheme` support before anything
   else. A page that renders badly in Drel will be rejected by the user before
   any feature is noticed.
3. For offline support, publish immutable versioned assets. Produce the exact
   resource-manifest bytes and hashes before signing the parent manifest; do
   not mutate a file at an already published version URL. **A missing chunk
   means a white screen offline** — include every asset, and use relative
   paths with no CDN dependency.
4. Give users explicit actions to download, update, or delete a package. A
   failed update must leave the prior complete version launchable.
5. Keep live data on the network and label cached data honestly. The package
   holds the UI shell, not the data.
6. Send a test push to the exact `appId + route`; test both the online fallback
   before installation and the local package launch after installation.
7. Validate on a physical iPhone: cold start in airplane mode, local
   interaction, recovery after the network returns, interrupted update, invalid
   hash rejection, deletion, and upgrade preservation. The simulator does not
   prove APNs or airplane-mode release behavior.

## Container adaptation

```html
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
```

```css
body {
  padding-top: env(safe-area-inset-top);
  padding-bottom: env(safe-area-inset-bottom);
}
```

Launch parameters arrive as ordinary query parameters:

```js
const params = new URLSearchParams(location.search);
const orderId = params.get('orderId');
```

## Reference fixtures

Live examples that prove each path:

| Fixture | Proves |
| --- | --- |
| `https://drel.app/test/offline/` | Strong offline install and hash verification |
| `https://drel.app/test/offline-network/` | Offline fallback with honest caching |
| `https://drel.app/test/actions/` | Declared native actions and the consent prompt |
| `https://drel.app/test/template/` | A reusable app skeleton and its packaging |

## When requirements exceed this skill

Do not invent an API to solve a request for native camera, scanning, clipboard,
file export, contacts, notifications, or background execution. Those are a
future Drel security-and-review decision, not a compatibility shortcut.
Explain the missing capability and keep the web app functional without it.
