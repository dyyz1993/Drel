#!/usr/bin/env bash
# Deploy the Drel Go server to a self-hosted machine.
#
# The script produces a complete, ready-to-run deployment package:
#
#   dist/drel-selfhosted          the static Linux binary
#   dist/drel-selfhosted.service  the systemd unit
#   dist/drel.env                 the environment file to review and copy
#   dist/reverse-proxy.caddyfile  a Caddy snippet
#   dist/DEPLOY.md                the steps for the target machine
#
# The binary is CGO-free and statically linked, so the target machine needs
# no Docker, no Swift toolchain and no language runtime at all.
#
# Usage:
#   bash tools/build-drel-selfhosted-package.sh --arch arm64 --domain hub.example.com
#   bash tools/build-drel-selfhosted-package.sh --arch amd64 --domain hub.example.com --out /tmp/pkg
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

ARCH="amd64"
DOMAIN=""
OUT=""

say() { printf '\n\033[0;34m== %s ==\033[0m\n' "$*"; }
ok()  { printf '\033[0;32m[OK]\033[0m %s\n' "$*"; }
bad() { printf '\033[0;31m[FAIL]\033[0m %s\n' "$*"; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch) ARCH="$2"; shift 2 ;;
    --domain) DOMAIN="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) bad "Unknown argument: $1" ;;
  esac
done

[[ -n "$DOMAIN" ]] || bad "Pass --domain <your-hostname>."
OUT="${OUT:-$ROOT/build/selfhosted-package}"

command -v go >/dev/null 2>&1 || bad "Go is required to build the binary."

say "Building the static Linux binary for $ARCH"
DREL_NATIVE_ARCH="$ARCH" DREL_NATIVE_OUTPUT_DIR="$OUT/dist" \
  bash "$ROOT/tools/build-drel-selfhosted-native.sh"
[[ -f "$OUT/dist/drel-selfhosted" ]] || bad "The build produced no binary."
ok "Built $(ls -lh "$OUT/dist/drel-selfhosted" | awk '{print $5}') static binary"

# Confirm it really is a static Linux executable.
if command -v file >/dev/null 2>&1; then
  file "$OUT/dist/drel-selfhosted" | grep -qi "statically linked" \
    || bad "The binary is not statically linked."
  ok "Verified: statically linked, no runtime dependencies"
fi

say "Copying the systemd unit and the reverse-proxy snippet"
cp "$ROOT/Server/native/drel-selfhosted.service" "$OUT/dist/"

cat > "$OUT/dist/reverse-proxy.caddyfile" <<EOF
# Caddy: automatic TLS. The whole Drel surface is proxied, including the
# gateway routes and the Bark-compatible push paths.
$DOMAIN {
    encode zstd gzip
    reverse_proxy 127.0.0.1:8080
}
EOF

say "Generating the environment file"
GATEWAY_KEY="$(
  openssl genpkey -algorithm ed25519 -outform DER \
    | tail -c 32 | base64 | tr '+/' '-_' | tr -d '='
)"

(umask 077 && : > "$OUT/dist/drel.env")
chmod 600 "$OUT/dist/drel.env"
cat > "$OUT/dist/drel.env" <<EOF
# Drel self-hosted server — generated $(date -u +%Y-%m-%d)
# Fill in operator TODOs, then: chmod 600 drel.env
#
# The GATEWAY_PRIVATE_KEY below is the Ed25519 private key. It signs the
# application manifests the phone trusts. Anyone holding it can publish
# applications to your gateway, so treat it like a password.

# ── Where the phone reaches this server ─────────────────────────────
DREL_SELF_HOSTED_PUBLIC_BASE_URL=https://$DOMAIN
DREL_SELF_HOSTED_NAME=Drel Self-hosted
DREL_LISTEN_ADDR=127.0.0.1:8080
DREL_DATA_DIR=/var/lib/drel-selfhosted

# ── The gateway (app identity, offline packages, native actions) ───
GATEWAY_ID=$DOMAIN
GATEWAY_NAME=Drel Gateway
GATEWAY_PUBLIC_BASE_URL=https://$DOMAIN
GATEWAY_KEY_ID=gw-$(date -u +%Y%m%d)
GATEWAY_PRIVATE_KEY=$GATEWAY_KEY

# ── Management authentication ───────────────────────────────────────
# Required for POST and DELETE on /api/v1/html-apps.
ADMIN_API_KEY=TODO-generate-a-long-random-value

# ── APNs delivery ───────────────────────────────────────────────────
# The community key in Server/community-apns/ works only for production notifications to the
# official Drel app. Replace all three values for your own app build.
APNS_ENVIRONMENT=production
APNS_TOPIC=com.webbridgekit.superapp
APNS_KEY_ID=4M53447M36
APNS_TEAM_ID=B45VZCNYU3
APNS_KEY_PATH=/etc/drel-selfhosted/secrets/AuthKey_4M53447M36.p8
EOF
ok "Wrote $OUT/dist/drel.env (mode 600)"

cat > "$OUT/DEPLOY.md" <<EOF
# Deploying Drel on this machine

The package contains a single static binary. The machine needs no Docker,
no Go, no Swift and no language runtime.

## 1. Prepare the target

Use a dedicated unprivileged system account named \`drel\` with group \`drel\`.
Copy the package over SSH into a private directory on the target.
Run the following from that directory after creating the account.

\`\`\`bash
sudo install -d -m 0750 -g drel /etc/drel-selfhosted /etc/drel-selfhosted/secrets
sudo install -d -m 0700 -o drel -g drel /var/lib/drel-selfhosted
sudo install -m 0755 dist/drel-selfhosted /usr/local/bin/drel-selfhosted
sudo install -m 0644 dist/drel-selfhosted.service /etc/systemd/system/drel-selfhosted.service
\`\`\`

## 2. Configure a fresh installation

Set \`ADMIN_API_KEY\` in \`dist/drel.env\` to a long random value.
For upgrades, preserve the existing environment file and gateway signing key.

\`\`\`bash
sudo test -e /etc/drel-selfhosted/drel-selfhosted.env || sudo install -m 0600 dist/drel.env /etc/drel-selfhosted/drel-selfhosted.env
\`\`\`

For the stock Drel app, obtain the community APNs key separately from
\`Server/community-apns/\` in the Drel repository. Install it at
\`/etc/drel-selfhosted/secrets/AuthKey_4M53447M36.p8\` with group
\`drel\` and mode 0640. For your own app build, replace \`APNS_TOPIC\`,
\`APNS_KEY_ID\`, \`APNS_TEAM_ID\`, and \`APNS_KEY_PATH\` together.

## 3. Start the service

\`\`\`bash
sudo systemctl daemon-reload
sudo systemctl enable --now drel-selfhosted
sudo systemctl status drel-selfhosted
\`\`\`

## 4. Put it behind HTTPS

Caddy (automatic TLS) — copy \`dist/reverse-proxy.caddyfile\` to
\`/etc/caddy/Caddyfile\`.

## 5. Verify

\`\`\`bash
curl https://$DOMAIN/health
# { "status": "ok", "version": "...", "apnsReady": true }

curl https://$DOMAIN/api/v1/gateway
# { "publicKeyID": "...", "publicKey": "..." }
\`\`\`

Then run the full contract suite from the repository:

\`\`\`bash
bash tools/verify-drel-backend-contract.sh \\
  --base https://$DOMAIN \\
  --admin-key "\${ADMIN_API_KEY:?set ADMIN_API_KEY first}"
\`\`\`

## 6. Import it on the phone

Drel → Settings → Self-hosted Push (or Gateway) → scan or paste
\`https://$DOMAIN\`.
EOF

say "Package ready"
ok "$OUT"
echo
echo "  dist/drel-selfhosted          the binary"
echo "  dist/drel-selfhosted.service  systemd unit"
echo "  dist/drel.env                 environment file (fill in operator TODOs)"
echo "  dist/reverse-proxy.caddyfile   Caddy config"
echo "  DEPLOY.md                      the steps for the target machine"
