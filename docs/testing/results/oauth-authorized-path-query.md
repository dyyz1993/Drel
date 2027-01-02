# Authorized path — a query string is allowed, a credential in it is not

`authorization.fetch` refused every path that carried a `?` with `path
outside declaration` (issue #122). A page could not call an API that takes its
arguments in the query string; VOT sent each parameter in a request header of
its own (`X-VOT-Query`) to get around it.

## What was seen (2027-01-02)

Read from `DrelOAuthManifestValidator.isAuthorizedPath` on main `67a3b18`
(`SuperApp/Sources/OAuth/DrelOAuthManifest.swift`): a `?` or a `#` anywhere in
the path was refused, and the rest of the path was checked as sent only —
under the prefix, no `//`, no `..`, no NUL byte. The tests below measured what
that meant:

- `/api/jobs/x/events?since=1700000000&order=desc` was refused, although it
  carries no credential, as was every other path with a query.
- The path check did not look through percent-encoding: `/api/%2e%2e/x`
  (a dot segment) and `/api/a%2F%2Fb` (an empty segment) passed, and so did a
  backslash (`/api/a%5Cb`) and a control character other than NUL
  (`/api/x\ny`).

## The rule now

- What lies before `?` must be under the declared prefix and may not carry a
  fragment, an empty segment, a `..`, a backslash or a control character, read
  as sent and once percent-decoded.
- A query may carry ordinary arguments. A parameter is refused by name — `t`,
  `assertion`, `password`, `passwd`, `apikey`, `api_key`, `api-key`,
  `device_key`, a name ending in `secret`, or a name containing `token` that
  has a value and does not start with `page` or `next` (a paging cursor such
  as `pageToken` or `next_token` is not a credential). The name is read as
  sent, decoded once and decoded twice, lower-cased, so `access%5Ftoken` and
  `access%255Ftoken` are `access_token`; `+` counts as a space. A query that
  cannot be decoded is refused.

A URL reaches server and proxy logs, which is why a credential travels only in
the headers the broker adds; the list of names is a judgement of what a server
would read as a credential, not a complete inventory of every API.

## Verification

| Check | Result |
|---|---|
| `DrelOAuthManifestValidationTests` built with `swiftc` on the macOS SDK against the rule of `67a3b18` (the two source files and a one-symbol stub of `WebBridgeKit`, no Xcode project) | 6 tests run, 17 failed assertions: the 13 authorized paths with a query refused, 4 escapes let through |
| The same tests against the new rule | 6 tests run, 0 failures |
| Standalone harness, 55 cases (17 authorized, 38 refused), the new functions cut out of the App source by script rather than copied | 55 passed, 0 failed |
| `swiftlint lint` on the two changed files | no finding |
| CI `Build` job (the unit tests on the iOS simulator SDK) | recorded in the pull request |

The raw outputs and the scripts that reproduce the first three rows are kept
with the session evidence of 2027-01-02 outside the repository; the three tests
are the lasting check.
