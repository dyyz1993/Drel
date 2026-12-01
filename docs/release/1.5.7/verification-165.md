# Drel 1.5.7 verification (build 165)

Date: 2026-12-01. Scope: "add app by address" accepts LAN / plain-HTTP
URLs; push fallback unchanged.

## Unit tests (simulator, iPhone 15 / iOS 18.3)

`DrelTests/DrelAppOpenFallbackTests`: 10 tests, 0 failures.

- `testUserProvidedRegistrationURLAcceptsLANAndPlainHTTP` —
  `http://192.168.1.10:8080/index.html`, `http://nas.local:5000/`,
  `http://127.0.0.1:9000/` accepted; userinfo / ftp / file rejected.
- `testPushFallbackStillRejectsLANURLs` — a push carrying
  `http://192.168.1.10/admin` does not open that URL; derivation answers
  instead (strict boundary unchanged).

Negative control: the same run asserts the push fallback keeps rejecting
private hosts for derived app IDs (`testDeriveStartURLRejectsPrivateAndReservedHosts`).

## Gates

- `tools/verify-deliverable-boundaries.sh`: 7 passed, 0 failed.
- `tools/verify-l10n-keys.py`: 579 keys, both locales complete.
- `tools/verify-release-notes.py` / `tools/verify-release-identity.py`
  `--marketing 1.5.7 --build 165`: pass (CI commit run).
- `plutil -lint SuperApp/Sources/Info.plist`: OK.
