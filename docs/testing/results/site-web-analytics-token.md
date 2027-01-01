# Website Web Analytics — the beacon reports from a JS-snippet site

The website's visit counter never recorded a page view. `site.js` installs
the Cloudflare Web Analytics beacon by hand (the Pages project has no
automatic injection), and the token it carried from 2026-10-27 (`f02a97a`)
was the one of the drel.app zone's "Automatic setup" site.

## What was seen (2027-01-02)

- The live homepage, read in a headless Chrome on a Linux runner
  (run `53166614035`, four sessions at 1280 and 390 px), logged six lines per
  session, all of them the beacon's request being refused:
  `Access to XMLHttpRequest at 'https://cloudflareinsights.com/cdn-cgi/rum'
  from origin 'https://drel.app' has been blocked by CORS policy` and
  `Failed to load resource: net::ERR_FAILED`.
- In the Cloudflare dashboard that "Automatic setup" site showed 0 page views
  and 0 visits over four months. A "JS Snippet" site of the same account
  (`xbrowser.dev`) had recorded its visits, so the beacon itself works.

## Why

A beacon installed by hand reports to `cloudflareinsights.com/cdn-cgi/rum`
across origins, and that endpoint serves the sites created as "JS Snippet"
sites. The token of a zone's "Automatic setup" site is not accepted there
(the dashboard exposes the site, so nothing looked wrong). Inferred from the
dashboard comparison above; Cloudflare's documentation of the endpoint was
not consulted.

A probe with `curl` cannot tell the two apart: a composed `POST` to the
endpoint with `Origin: https://drel.app` answered 404 for the old token, for
the new one and for the token of a site known to work. Only a real beacon is
evidence.

## The change

A Web Analytics site for `drel.app` was created on 2027-01-02 as a "JS
Snippet" site (the dashboard's "Add a site", then the choice to use
`drel.app` as a host that does not belong to Cloudflare websites;
`auto_install: false`). `docs/site/assets/site.js` now carries its token.
The old "Automatic setup" site was left as it was.

## Verification

| Check | Result |
|---|---|
| Dashboard, old "Automatic setup" site | 0 page views over four months (before) |
| Live homepage, headless Chrome, old token (run `53166614035`) | 6 refused beacon lines per session (before) |
| A real beacon with the new token, sent from `https://drel.app` in the signed-in browser | the new site's row went from `0 0` to `1 1` within three minutes |
| `python3 tools/verify-drel-site.py --dir build/drel-site-staging` on the change | `Summary: all checks passed.` |
| Live homepage, headless Chrome, after the deploy | recorded in the pull request |
