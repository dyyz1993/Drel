# Site reference pages — verification

The pages built from generated catalogs — the Bridge API reference, the
offline packages reference, the self-hosted guide and the docs index pages —
are read in Chrome on the built site by `tools/verify-site-pages.mjs`.

## What the check reads

At 390 (Chinese) and 1280 (`?lang=en`) it opens `/docs/bridge/`,
`/docs/offline/` and `/self-hosted/`, and `/docs/zh/` and `/docs/versions/`
at 390, and expects: the interactive view mounts; `#load-status` carries no
load error; the document does not overflow the viewport; no console error or
failed request is logged. On the Bridge page the catalog lists its groups and
searching `haptic` narrows the count (titles are translated, so only the
count is compared). On the self-hosted page the stored-content guide's JSON
parses and the section follows the page's language toggle.

## Reproduce

```sh
DREL_SKIP_DIAGRAMS=1 bash tools/build-drel-site.sh
python3 tools/serve-drel-site.py --port 8788 &
BROWSER=local CHROME_PATH="$(command -v google-chrome)" SHOT_DIR=verify \
  node tools/verify-site-pages.mjs http://127.0.0.1:8788
```

It runs in the `📋 Repository Conventions` job right after
`verify-site-flow.mjs`, on the site that job already built. Screenshots are
only written to `SHOT_DIR`; the hosted Linux image has no CJK font, so a
Chinese page screenshots as boxes there unless `fonts-noto-cjk` is installed
first.

## What it found on 2027-01-01

- `/docs/zh/` requested `/favicon.ico` and logged a 404: seven pages
  (`/launch/`, `/docs/zh/`, `/lab/v1/` and four test pages) had no icon link
  while every other page points at `/assets/drel-mark.svg` (PR #226).
- The screenshot showed the Chinese developer guide still describing 1.5.5
  as "in review" (PR #227); that line is read by eye, not by the check.

## Result

- Temporary runs [53102634592](https://github.com/dyyz1993/Drel/actions/runs/53102634592)
  and [53102958296](https://github.com/dyyz1993/Drel/actions/runs/53102958296)
  (the second with `fonts-noto-cjk`, so the Chinese screenshots are
  legible): the pages 32 passed, 0 failed; `verify-site-flow.mjs` 13 passed,
  0 failed; `verify-drel-site.py` passed. Screenshots of the second run are
  on the `evidence/site-226` branch and in PR #226's comment.
- PR #228 added the check to the Repository Conventions job; its first run
  there: 32 passed, 0 failed (and 13 passed, 0 failed for the flow check).
- The site deploy [53103925197](https://github.com/dyyz1993/Drel/actions/runs/53103925197)
  (main `2a2d7f6`) passed the patch-scope CI gate, uploaded 31 files and
  verified 4 of 4 sampled files live; `/self-hosted/`, `/docs/bridge/`,
  `/docs/offline/` and `/docs/zh/` then answered 200 with the new content.

Known, not fixed: after a search the Bridge page keeps the previously
selected entry in its detail pane until a result is chosen.
