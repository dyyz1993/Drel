# ADR-0007: Hand private gateways the hourly APNs provider token instead of relaying their messages

## Status

Accepted — 2026-12-31 (the operator's decision: "方案 2"). Code merged before
activation; activation is the Worker deployment described under Consequences.

## Context

ADR-0004 kept the APNs signing credential with the operator and made every
private gateway's notification pass through `api.drel.app` as an opaque
envelope. That kept the content blind, but left three things with the
operator: the delivery path (an outage of the official service is an outage
of every private gateway), the metadata of every message (time, size,
frequency, Cloudflare request logs), and the APNs device tokens of every
device paired with a private gateway.

Since then the premise of ADR-0004 changed: the repository publishes a
community provider key on purpose (`Server/community-apns/README.md`), so a
holder of the signing credential is no longer a privilege the operator can
withhold. APNs accepts a provider token for one hour at most and offers no
longer-lived credential, so a gateway that talks to APNs itself must be able
to mint a token every hour — either by holding the key or by being handed a
fresh token.

## Decision

The official Worker keeps the key and hands out the token:
`GET /managed-push/apns-token` returns the provider token the official
service itself uses, with its issue and expiry times, the APNs host and the
topic. The `ManagedPushRegistry` Durable Object stores that one token and
mints a new one at most once every 50 minutes, so every gateway in the fleet
presents the same token instead of each signing its own — APNs limits how
often one key may present a fresh token, and a fleet of independent signers
would spend that budget for everyone, the official service included.

The private gateway template delivers to APNs itself with that token. The
envelope is sealed in the gateway exactly as before; APNs and the official
service see ciphertext. In this mode registration no longer reaches the
official service: the gateway keeps the APNs device token in its own Durable
Object, and the official registry holds nothing about the device.

The Go relay (`Server/native`) can take the same route: `DREL_APNS_TOKEN_URL`
replaces the five `APNS_*` variables, so a host that keeps no `.p8` can
reach the stock App too: it fetches the token on the same schedule and sends
to Apple itself.

The endpoint is unauthenticated. The token lets its holder do what the
published key already lets anyone do — reach devices whose APNs token they
know — and nothing more. Adding a per-gateway credential would create state
to manage without removing any capability.

## Consequences

- A private gateway's messages touch two parties: the owner's Worker and
  Apple. The official service sees one request per gateway per hour and no
  message, recipient or device token.
- ADR-0004's managed delivery stays available unchanged for gateways deployed
  before this decision; they keep forwarding until their owner redeploys.
- The official service becomes an hourly dependency: if it is down when a
  gateway's token runs out, that gateway cannot deliver until the token is
  refreshed or the service returns. A gateway keeps using its current token
  until one minute before it expires.
- Revoking the community key at Apple ends delivery for every self-hosted
  relay and every private gateway at once, exactly as it already would.
- The honest description changes from "the official service forwards your
  encrypted notification" to "your Worker sends it to Apple; Drel hands your
  Worker an hourly APNs token and never sees the message".

## References

- `infra/cloudflare/drel-api-proxy/src/managed-push.js` (`providerToken`)
- `infra/cloudflare/drel-private/src/index.js` (direct delivery)
- `Server/native/main.go` (`DREL_APNS_TOKEN_URL`, `grant`)
- `Server/community-apns/README.md`
- `docs/adr/0004-drel-managed-opaque-apns-signer.md`
