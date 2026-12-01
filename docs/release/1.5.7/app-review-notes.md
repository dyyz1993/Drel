# Drel 1.5.7 App Review Notes

Status: prepared 2026-12-01 for build 165 (TestFlight).

## What changed

1.5.7 widens one user-initiated surface: the "add app by address" screen
(typing or scanning) now accepts plain HTTP and LAN addresses such as
`http://192.168.1.10:8080` or `http://nas.local:5000`, so apps served from
the user's own network open in Drel's normal in-app browser. This is
equivalent to typing the same address into Safari: the user chooses the
target, no capabilities are granted by opening it.

- URLs with an embedded userinfo component (`https://user@example.com`) are
  still rejected on this screen: they read as one host but navigate to
  another.
- The push-driven fallback is unchanged and stays strict: a remote push can
  only open public HTTPS addresses, and derived addresses still reject
  loopback, link-local (including cloud metadata), private, CGNAT,
  multicast, `.local` and IPv6 hosts.
- The app now declares `NSLocalNetworkUsageDescription` and keeps
  `NSAllowsLocalNetworking` so plain-HTTP LAN pages load; the first visit to
  the local network triggers the iOS local-network permission prompt, which
  the user can revoke at any time in Settings. No other entitlement,
  permission prompt or data collection was added, changed or removed.

## Capability surface

The Store build exposes the same 10 native actions as 1.5.6:

- `haptic`, `vibrate`, `share`, `fullscreen`, `addToHomeScreen` — transient,
  in-session, no standing grant
- `clipboard`, `getLocation` — require explicit persistent, user-revocable grant
- `sensors` — transient accelerometer/gyroscope stream, no standing grant
- `getCapabilities` — read-only query for actions declared and granted to the
  current trusted app
- `audioLevel` — live microphone sound level, requires system microphone
  permission + explicit grant
