# Edge version check — verification

The Worker deploy workflow's "Verify edge health and route validation" step
compares the live `/health` version with the `DREL_EDGE_VERSION` of the
commit it deployed.

## What went wrong on 2027-01-01

Run [53047110685](https://github.com/dyyz1993/Drel/actions/runs/53047110685)
(main `4592dd7`) deployed the approval-ID fix (PR #145) and then failed in
the verification step. The step asserted
`health["version"] == "2026.12.25-push-key-path"`, a literal from 2026-12-25,
while the live version had read `2026.12.31-apns-token` since PR #197; the
assertion stopped the script before its two route checks ran. Checked by hand
right after that deploy: `/health` was `ok` / `edge` / `apnsReady: true`;
`POST /push` without `appId` answered 400 `HTML app route requires an appId`;
an unknown device key answered 404 `no paired recipient`.

## Fix

PR #225 reads the expected version from the checked-out
`infra/cloudflare/drel-api-proxy/wrangler.jsonc` and bumps the version to
`2027.01.01-approval-id`, so `/health` records that the approval-ID fix is
live. The check was tried against a matching and a stale sample before it
was merged: the matching one passed, the stale one raised
`AssertionError: ('2026.12.31-apns-token', '2027.01.01-approval-id')`.

## Reproduce

```sh
gh run view 53101277919 --repo dyyz1993/Drel        # validate, deploy, verify
curl -s -A 'DrelReleaseCheck/1.0' https://api.drel.app/health
```

## Result

Run [53101277919](https://github.com/dyyz1993/Drel/actions/runs/53101277919)
(main `1a94cd9`, 06:37 UTC): validate, deploy and the verification step all
succeeded. `/health` at 06:38 UTC answered
`{"status":"ok","version":"2027.01.01-approval-id","apnsReady":true,"servedBy":"edge"}`.

Not verified here: the percent-decoding on the approval routes itself. The
routes check the device key against the registry before they look at the
request ID, so reaching that line needs a registered key; the behaviour is
covered by `infra/cloudflare/drel-api-proxy/test/approval-loop.test.js`, which
the `validate` job ran on both deploys.
