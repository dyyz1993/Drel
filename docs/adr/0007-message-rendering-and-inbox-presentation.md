# ADR-0007: Separate message content rendering from inbox presentation

- Status: Proposed
- Date: 2026-12-09

## Context

Drel currently has a unified Inbox row and a set of typed message-detail experiences. The message protocol defines content types such as `plain`, `markdown`, `image`, `qr`, `otp`, `chat`, and `approval`. The Inbox row already derives an icon, source label, preview, and state badge from message payload fields.

These are related but different concerns:

1. **Content type** answers what the payload contains and how its detail is rendered.
2. **List presentation** answers how an item should appear in a collection.
3. **Destination behavior** answers what happens when the user opens or acts on an item.

Conflating these concerns makes new message types and new list experiences increasingly expensive. In particular, a `chat` notification is currently a notification row that routes into a PWA conversation; it is not itself a first-class conversation list.

## Decision

Introduce a presentation-resolution layer between stored messages and UI components. Keep the existing Inbox presentation as the default and preserve existing payload behavior when no presentation hint is supplied.

### 1. Keep three independent axes

| Axis | Responsibility | Examples |
| --- | --- | --- |
| Content renderer | Render the message body/detail | plain, markdown, image, qr, otp, approval |
| List presentation | Render an item in a collection | notification, conversation, task, media, compact |
| Open/action behavior | Navigate or perform a safe action | open detail, open PWA route, copy, approve/reject |

A content type must not implicitly force a particular list layout.

### 2. Proposed list presentation modes

- `notification`: current compact inbox row; default and compatibility fallback.
- `conversation`: one row per conversation, showing participant/app identity, latest message preview, timestamp, and unread count.
- `task`: task/deployment summary with status and optional progress.
- `media`: thumbnail-led row for image/video/file payloads.
- `compact`: dense event/log row for high-volume operational messages.

A timeline is a collection/grouping mode rather than a per-message renderer. It can be added later without changing the message content protocol.

### 3. Presentation resolution

Resolve the presentation using this precedence:

1. Explicit, validated presentation hint from the message.
2. A local rule registered by the source app or channel.
3. Safe built-in inference from existing fields (for example, `chat` may suggest `conversation` only when a stable conversation identity exists).
4. `notification` fallback.

Unknown values, invalid metadata, or missing required identity must fall back to `notification`. The app must never trust arbitrary HTML or remote executable templates for native Inbox cells.

### 4. Conversation identity and aggregation

Conversation rows must be backed by a stable identity, not a display title. The preferred key is a source-scoped tuple such as:

```text
(sourceAppId, conversationId)
```

If a producer only supplies a route, Drel must not assume the route is a globally unique conversation ID. A producer may provide a dedicated `conversationId` in a future additive protocol revision. Existing `appId`, `route`, and string-only `params` remain supported.

Aggregation must preserve the underlying messages. Opening a conversation should pass the stable identity and route context to the owning PWA; Drel should not attempt to become the chat transport, store remote chat history, or implement replies in the Inbox.

### 5. Renderer boundaries

Use small, testable components with explicit inputs:

- **MessagePresentationResolver**: pure mapping from stored message metadata to a presentation descriptor.
- **Inbox row renderers**: notification, conversation, task, media, compact.
- **Message detail renderers**: retain the existing native detail implementations for Markdown, image, QR, OTP, and approval.
- **Fallback renderer**: always available for unknown or malformed message types.

Renderers must not own persistence, routing policy, network credentials, or message lifecycle. Those remain in the existing view model/services/coordinators.

### 6. Compatibility and migration

- Existing messages without a presentation hint continue to render exactly as notification rows.
- Existing `type` values and required fields do not change in this phase.
- Existing message detail routes and actions remain authoritative.
- Additive metadata must be optional and ignored by older clients.
- Do not silently merge messages from different source apps.
- Preserve unread, pinned, grouped, copy, accessibility, and offline behavior.

## Rollout

### Phase 1 — Contract and resolver

- Document the presentation descriptor and fallback rules.
- Add a pure resolver and unit tests in the app layer.
- Keep the current Inbox cell as the default renderer.
- Add diagnostics for unsupported presentation hints.

### Phase 2 — Conversation view

- Add an Inbox/Conversations view switch.
- Aggregate only messages with a stable source-scoped conversation key.
- Show latest preview, unread count, and last activity.
- Opening a row deep-links to the owning PWA; no native chat transport is introduced.

### Phase 3 — Task and media renderers

- Add task and media row renderers using existing payload fields.
- Add optional structured progress/media metadata only where required.
- Keep a notification fallback for every renderer.

### Phase 4 — Timeline and extension points

- Add timeline grouping for operational event streams.
- Consider a constrained app-provided preview descriptor; do not accept arbitrary remote HTML or scripts in the native Inbox.

## Acceptance criteria

- Existing payload fixtures render identically when no presentation hint is present.
- Every message resolves to exactly one supported list presentation or the notification fallback.
- A `chat` message without a stable conversation identity does not get incorrectly aggregated.
- Messages from different source apps never collide into one conversation.
- Conversation unread counts and latest previews are deterministic.
- Unknown presentation values cannot crash the Inbox.
- All new rows preserve accessibility labels and stable identifiers.
- Existing detail actions and navigation continue to work.

## Consequences

This introduces a small abstraction layer and a second collection experience, but avoids multiplying message payload types for purely visual differences. It also keeps Drel's product boundary clear: Drel owns notification delivery, inbox organization, native previews, and app launching; the PWA owns its business-specific conversation experience.
