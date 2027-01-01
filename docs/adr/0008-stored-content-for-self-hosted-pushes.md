# ADR-0008: Store long push content in the self-hosted gateway and send the phone a reference

## Status

Accepted — 2026-12-31 (the operator's decision: "按这个流程去搞"). Self-hosted
gateways only; the official service is unchanged.

## Context

An APNs notification carries at most 4 KB, and every Drel line today puts the
message's text into that notification: the official service forwards the
portable fields as they are, the managed path caps the envelope at 3200 bytes,
the private Cloudflare gateway caps the request at 8 KB and the envelope at
3200 characters, and the Go relay forwards a 64 KB request's fields into the
notification. A long markdown report or an HTML page cannot be pushed, and
the phone renders the detail view straight from the notification's `markdown`
or `body`.

The product already uses the other shape of delivery in two places: an app
published through `publish_offline_app` is stored in the gateway and fetched
by the phone when the user taps the install notification, and the official
service keeps a short history that the inbox back-fill pulls. Messages have
no such path.

The operator's requirements: self-hosted deployments accept content of any
size the platform allows; the gateway stores the content when the push
arrives; the notification carries a reference; the phone fetches and renders
when it opens the message; a package (zip) may be pushed and unpacked by the
phone. The official service must not store content — it would spend the
operator's storage and make "Drel never sees a message" untrue.

## Decision

**A self-hosted gateway stores content and the notification references it.**
`POST /push` accepts an optional `content` object next to `title` and `body`:
a markdown text, an HTML document, or a zip package (`index.html` and
relative assets, the file types `publish_offline_app` accepts). The gateway
seals it to the phone's encryption public key with the same envelope format
as a notification (`drel.push-envelope.v1`), stores the sealed envelope, and
delivers a notification whose payload carries `title`, a short `body` and a
`contentRef` (id, path, kind, size, SHA-256). A sender who seals the
notification themselves stores the content first
(`POST /self-hosted/content`) and puts the returned `contentRef` inside
their own envelope.

**The phone fetches on open.** When the user opens a message that carries a
`contentRef`, Drel calls `GET /api/v1/content/{id}?reader=…` with the
pairing's reader token (the Cloudflare gateway's is the one that already
reads the app catalog; the Go relay has none and issues one with each
registration), decrypts
the envelope with the device's private key — the code that opens
notifications opens this too — keeps the result in Application Support, and
renders it: markdown and HTML in the detail view's web view, a package from
its unpacked directory. A cached message opens offline; one that was never
fetched says it needs a connection.

**The official service does not store content.** Its limits stay as they
are.

**Apps stay in the app catalog.** A published app is versioned, permissioned
and updatable; a pushed page is one message. Both use the gateway's storage
and the same fetch–verify–cache steps, but a pushed page never becomes an
app and `publish_offline_app` is unchanged.

### Limits and cleanup

The gateway bounds what it stores by configuration, not by a constant in the
code, and the defaults follow the platform:

| | Cloudflare private gateway | Go relay |
| --- | --- | --- |
| One content, before sealing | 8 MiB (`DREL_CONTENT_MAX_BYTES`) | 64 MiB (`DREL_CONTENT_MAX_BYTES`) |
| Kept until fetched | 30 days (`DREL_CONTENT_RETENTION_DAYS`) | 30 days |
| Kept after the phone fetched it | 7 days (`DREL_CONTENT_FETCHED_RETENTION_DAYS`) | 7 days |
| Total per gateway | 200 MiB, oldest first (`DREL_CONTENT_MAX_TOTAL_BYTES`) | 1 GiB |

The Cloudflare numbers are the platform's: 128 MB of memory per isolate
holds the request, its decoded copy and the sealed copy at once, and one
SQLite row holds at most 8 MB, so larger envelopes are stored in 4 MB
chunks. The free plan holds 1 GB per object and 5 GB per account, which is
why the total is capped and why content that was fetched is deleted after a
week. Cleanup runs on every write.

The phone bounds its own copy the same way: a deleted message takes its
content with it, and at most 256 MiB are kept, the oldest first.

### Package rules

A package is unpacked into a directory of its own under Application Support:
at most 256 entries, at most 64 MiB unpacked, no absolute paths or `..`, no
symbolic links, and only the file types the app catalog accepts. The detail
view loads `index.html` from that directory and may read nothing outside it.

## Consequences

- A self-hosted gateway now holds message content. What it holds is sealed:
  at rest only the envelope is there, the fetch needs the pairing's reader
  token, and only the phone's private key opens it. The gateway does see the
  content once, in the request that stores it — it is the one sealing it —
  the same way the private gateway already sees the title and body of a
  direct push; a sender who needs the gateway to see nothing keeps using
  `drelEnvelope`, which stays limited to the notification's size. The honest
  description of the private gateway becomes "your Worker stores your content
  sealed and hands Apple a reference; Drel issues the hourly token and sees
  nothing".
- The notification still shows title and body on the lock screen; the
  content appears when the message is opened. A phone that is offline when
  the user opens a message it never fetched shows a "needs a connection"
  state instead of the content.
- Deleting a pairing deletes its content; `POST /unregister` removes it with
  the device's other records.
- Senders who keep using short pushes notice nothing: a push without
  `content` is delivered as before.
- The Go relay seals content with the device's registered public key in
  direct mode too, so stored content is sealed there even though that
  relay's short notifications are plain.

## References

- `docs/api/drel-selfhosted-push.md` (the contract, section 长内容)
- `infra/cloudflare/drel-private/src/content.js` (store, seal, fetch, cleanup)
- `infra/cloudflare/drel-private/src/index.js` (`/push`, `/self-hosted/content`, `/api/v1/content/{id}`)
- `Server/native/content_store.go` (the Go relay's store, seal, fetch, cleanup)
- `SuperApp/Sources/Push/DrelStoredContent.swift` (reference, open, verify, unpack, cache)
- `SuperApp/Sources/Push/DrelStoredContentLoader.swift` (fetch from the gateway)
- `SuperApp/Sources/Controllers/Message/MessageDetailViewController+StoredContent.swift` (what opens)
- `NotificationServiceExtension/PushCrypto.swift`, `SuperApp/Sources/Push/` (envelope opening, unchanged crypto)
- `docs/adr/0003-drel-selfhosted-direct-encrypted-push.md`, `docs/adr/0007-shared-apns-provider-token-for-private-gateways.md`
