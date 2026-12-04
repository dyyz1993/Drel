-- Drel issue #50: SDK Lab feedback reports (redacted, truncated payloads).
-- Apply with: wrangler d1 migrations apply drel-sdk-feedback --remote
CREATE TABLE IF NOT EXISTS sdk_feedback (
  id TEXT PRIMARY KEY,
  created_at TEXT NOT NULL DEFAULT (datetime('now')),
  device_key_hash TEXT NOT NULL,
  app_version TEXT NOT NULL,
  build TEXT NOT NULL,
  sdk_version TEXT NOT NULL,
  os TEXT NOT NULL,
  device_model TEXT NOT NULL,
  entries_json TEXT NOT NULL,
  message TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS sdk_feedback_created_at ON sdk_feedback (created_at);
-- Rate limiting and per-device lookups without ever storing the device key.
CREATE INDEX IF NOT EXISTS sdk_feedback_device_key_hash ON sdk_feedback (device_key_hash, created_at);
