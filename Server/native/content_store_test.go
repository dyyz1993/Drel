package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// contentAPNS is Apple for a test: it records every request and answers the
// next status in answers, or 200.
type contentAPNS struct {
	mu       sync.Mutex
	requests []map[string]any
	answers  []int
}

func (a *contentAPNS) answer() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.answers) == 0 {
		return http.StatusOK
	}
	next := a.answers[0]
	a.answers = a.answers[1:]
	return next
}

func (a *contentAPNS) count() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	return len(a.requests)
}

func (a *contentAPNS) last(t *testing.T) map[string]any {
	t.Helper()
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.requests) == 0 {
		t.Fatal("no APNs request was made")
	}
	return a.requests[len(a.requests)-1]
}

func newContentServer(t *testing.T, limits contentLimits) (*server, *contentAPNS, string) {
	t.Helper()
	apple := &contentAPNS{}
	stub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var payload map[string]any
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Errorf("decode APNs payload: %v", err)
		}
		apple.mu.Lock()
		apple.requests = append(apple.requests, payload)
		apple.mu.Unlock()
		w.WriteHeader(apple.answer())
	}))
	t.Cleanup(stub.Close)
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	st, err := newStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	dataDir := t.TempDir()
	cs, err := newContentStore(dataDir, limits)
	if err != nil {
		t.Fatal(err)
	}
	c := config{PublicURL: "https://push.example.test", APNSTopic: "com.webbridgekit.superapp", APNSEnv: "production", Content: limits}
	return &server{cfg: c, store: st, apns: newAPNSWithClient(c, key, stub.Client(), stub.URL), content: cs}, apple, dataDir
}

// pairDevice pairs and registers one phone with a real X25519 identity, the
// way the app does, and returns what the phone holds afterwards.
type pairedPhone struct {
	deviceKey string
	reader    string
	private   *ecdh.PrivateKey
	public    string
}

func pairDevice(t *testing.T, h http.Handler, deviceKey string) pairedPhone {
	t.Helper()
	pair := jsonRequest(t, h, http.MethodPost, "/self-hosted/pairings", nil)
	if pair.Code != http.StatusOK {
		t.Fatalf("pair returned %d: %s", pair.Code, pair.Body.String())
	}
	var ticket struct {
		Token string `json:"pairingToken"`
	}
	if err := json.NewDecoder(pair.Body).Decode(&ticket); err != nil {
		t.Fatal(err)
	}
	private, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	registered := jsonRequest(t, h, http.MethodPost, "/self-hosted/register", map[string]string{
		"pairingToken": ticket.Token, "deviceToken": "token-" + deviceKey, "deviceKey": deviceKey,
		"encryptionPublicKey": base64.RawURLEncoding.EncodeToString(private.PublicKey().Bytes()),
	})
	if registered.Code != http.StatusOK {
		t.Fatalf("register returned %d: %s", registered.Code, registered.Body.String())
	}
	var answer struct {
		Reader string `json:"reader"`
	}
	if err := json.NewDecoder(registered.Body).Decode(&answer); err != nil {
		t.Fatal(err)
	}
	if !pairingTokenPattern.MatchString(answer.Reader) {
		t.Fatalf("registration did not hand out a reader token: %q", answer.Reader)
	}
	return pairedPhone{deviceKey: deviceKey, reader: answer.Reader, private: private,
		public: base64.RawURLEncoding.EncodeToString(private.PublicKey().Bytes())}
}

func contentRequest(t *testing.T, h http.Handler, method, path string, body any) (int, map[string]any) {
	t.Helper()
	response := jsonRequest(t, h, method, path, body)
	var decoded map[string]any
	if response.Body.Len() > 0 {
		if err := json.Unmarshal(response.Body.Bytes(), &decoded); err != nil {
			t.Fatalf("%s %s: body is not JSON: %s", method, path, response.Body.String())
		}
	}
	return response.Code, decoded
}

// openEnvelope is written from the contract (docs/api/drel-selfhosted-push.md),
// not shared with the relay: the phone's side of the seal. It returns the
// decrypted bytes so their size and digest can be checked against the
// reference the notification carried.
func openEnvelope(t *testing.T, private *ecdh.PrivateKey, encoded string) (map[string]any, []byte) {
	t.Helper()
	raw, err := base64.RawURLEncoding.DecodeString(encoded)
	if err != nil {
		t.Fatal(err)
	}
	var e envelope
	if err := json.Unmarshal(raw, &e); err != nil {
		t.Fatal(err)
	}
	ephemeralRaw, err := base64.RawURLEncoding.DecodeString(e.EphemeralPublicKey)
	if err != nil {
		t.Fatal(err)
	}
	ephemeral, err := ecdh.X25519().NewPublicKey(ephemeralRaw)
	if err != nil {
		t.Fatal(err)
	}
	shared, err := private.ECDH(ephemeral)
	if err != nil {
		t.Fatal(err)
	}
	// HKDF-SHA256, empty salt, info = schema|messageID|createdAt|expiresAt.
	info := []byte(fmt.Sprintf("%s|%s|%d|%d", e.Schema, e.MessageID, e.CreatedAt, e.ExpiresAt))
	mac := hmac.New(sha256.New, make([]byte, 32))
	mac.Write(shared)
	prk := mac.Sum(nil)
	mac = hmac.New(sha256.New, prk)
	mac.Write(info)
	mac.Write([]byte{1})
	key := mac.Sum(nil)
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatal(err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatal(err)
	}
	data, err := base64.RawURLEncoding.DecodeString(e.Ciphertext)
	if err != nil {
		t.Fatal(err)
	}
	plain, err := gcm.Open(nil, data[:12], data[12:], nil)
	if err != nil {
		t.Fatalf("the envelope does not open with the phone's key: %v", err)
	}
	var payload map[string]any
	if err := json.Unmarshal(plain, &payload); err != nil {
		t.Fatal(err)
	}
	return payload, plain
}

func fetchContent(t *testing.T, h http.Handler, ref map[string]any, reader string) (int, map[string]any) {
	t.Helper()
	return contentRequest(t, h, http.MethodGet, ref["path"].(string)+"?reader="+reader, nil)
}

func TestStoredContentIsSealedReferencedAndFetched(t *testing.T) {
	s, apple, _ := newContentServer(t, contentLimits{MaxBytes: 4096, MaxTotalBytes: 11000})
	h := s.handler()
	phone := pairDevice(t, h, "phone-one")

	_, descriptor := contentRequest(t, h, http.MethodGet, "/.well-known/drel-push.json", nil)
	if descriptor["contentPath"] != "/api/v1/content/{id}" || descriptor["contentMaxBytes"] != float64(4096) {
		t.Fatalf("descriptor does not advertise stored content: %#v", descriptor)
	}

	// A markdown report too long for a notification.
	markdown := "# 周报\n\n这一段比一条通知能装下的要长。" + strings.Repeat("正文。", 400)
	status, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "本周周报", "body": "点开查看",
		"content": map[string]any{"kind": "markdown", "markdown": markdown},
	})
	if status != http.StatusOK {
		t.Fatalf("push with content returned %d", status)
	}
	sent := apple.last(t)
	if sent["title"] != "本周周报" || sent["body"] != "点开查看" {
		t.Fatalf("the notification lost its title or body: %#v", sent)
	}
	if _, rides := sent["markdown"]; rides {
		t.Fatal("the long text rides in the notification")
	}
	ref, ok := sent["contentRef"].(map[string]any)
	if !ok {
		t.Fatalf("the notification carries no contentRef: %#v", sent)
	}
	id, _ := ref["id"].(string)
	if !contentIDPattern.MatchString(id) || ref["path"] != contentPathPrefix+id || ref["kind"] != "markdown" {
		t.Fatalf("the reference has the wrong shape: %#v", ref)
	}

	// Fetched with the reader token the registration handed out, opened with
	// the phone's private key: the same algorithm that opens notifications.
	status, fetched := fetchContent(t, h, ref, phone.reader)
	if status != http.StatusOK || fetched["schema"] != contentSchema || fetched["id"] != id {
		t.Fatalf("fetch returned %d: %#v", status, fetched)
	}
	opened, plain := openEnvelope(t, phone.private, fetched["envelope"].(string))
	sum := sha256.Sum256(plain)
	if opened["markdown"] != markdown || opened["kind"] != "markdown" || opened["messageId"] != id {
		t.Fatalf("the envelope does not hold what was sent: %#v", opened)
	}
	if ref["sha256"] != hex.EncodeToString(sum[:]) || ref["bytes"] != float64(len(plain)) {
		t.Fatalf("the reference does not describe the decrypted bytes: %#v against %d bytes %s", ref, len(plain), hex.EncodeToString(sum[:]))
	}
	envelopeJSON, _ := base64.RawURLEncoding.DecodeString(fetched["envelope"].(string))
	var sealed envelope
	_ = json.Unmarshal(envelopeJSON, &sealed)
	if sealed.ExpiresAt-sealed.CreatedAt != 30*86400 {
		t.Fatalf("content is sealed for %d seconds, not the retention period", sealed.ExpiresAt-sealed.CreatedAt)
	}

	// Only this phone's reader token reaches it.
	path := contentPathPrefix + id
	for _, wrong := range []string{"", "?reader=", "?reader=" + phone.deviceKey, "?reader=" + strings.Repeat("x", 43)} {
		if code, _ := contentRequest(t, h, http.MethodGet, path+wrong, nil); code != http.StatusUnauthorized {
			t.Fatalf("fetch with reader %q answered %d", wrong, code)
		}
	}
	for _, missing := range []string{contentPathPrefix + strings.Repeat("z", 22), contentPathPrefix + "not-an-id", contentPathPrefix} {
		if code, _ := contentRequest(t, h, http.MethodGet, missing+"?reader="+phone.reader, nil); code != http.StatusNotFound {
			t.Fatalf("fetch of %s answered %d", missing, code)
		}
	}
	// Another phone's reader token, or another phone's push, cannot reach it.
	other := pairDevice(t, h, "phone-two")
	if code, _ := fetchContent(t, h, ref, other.reader); code != http.StatusNotFound {
		t.Fatalf("another phone's reader token fetched it: %d", code)
	}
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": other.deviceKey, "title": "x", "body": "y", "contentRef": id,
	}); code != http.StatusNotFound {
		t.Fatalf("another phone pushed a reference it does not own: %d", code)
	}

	// A package is stored the same way; its entries are checked by the phone.
	pkg := base64.StdEncoding.EncodeToString([]byte{0x50, 0x4b, 0x03, 0x04, 0, 0, 0, 0, 1, 2, 3})
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "小工具", "body": "打开",
		"content": map[string]any{"kind": "package", "package": pkg},
	}); code != http.StatusOK {
		t.Fatalf("package push returned %d", code)
	}
	packageRef := apple.last(t)["contentRef"].(map[string]any)
	if packageRef["kind"] != "package" {
		t.Fatalf("package reference: %#v", packageRef)
	}
	_, packageBody := fetchContent(t, h, packageRef, phone.reader)
	packagePayload, _ := openEnvelope(t, phone.private, packageBody["envelope"].(string))
	if packagePayload["package"] != pkg || packagePayload["entry"] != "index.html" {
		t.Fatalf("package envelope: %#v", packagePayload)
	}

	// A sender who seals the notification themselves stores the content first
	// and puts the reference inside their own envelope.
	before := apple.count()
	status, stored := contentRequest(t, h, http.MethodPost, "/self-hosted/content", map[string]any{
		"deviceKey": phone.deviceKey, "content": map[string]any{"kind": "html", "html": "<!doctype html><p>报告</p>"},
	})
	if status != http.StatusOK || stored["schema"] != contentSchema {
		t.Fatalf("store returned %d: %#v", status, stored)
	}
	storedRef := stored["contentRef"].(map[string]any)
	if storedRef["kind"] != "html" || apple.count() != before {
		t.Fatalf("storing alone must notify nobody: %#v, %d requests", storedRef, apple.count()-before)
	}
	status, _ = contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "报告", "body": "打开", "contentRef": storedRef,
	})
	if status != http.StatusOK {
		t.Fatalf("push by reference returned %d", status)
	}
	if carried := apple.last(t)["contentRef"]; fmt.Sprint(carried) != fmt.Sprint(storedRef) {
		t.Fatalf("the notification carried %#v, not the stored reference %#v", carried, storedRef)
	}
	if code, _ := contentRequest(t, h, http.MethodPost, "/self-hosted/content", map[string]any{
		"content": map[string]any{"kind": "html", "html": "<p>x</p>"},
	}); code != http.StatusNotFound {
		t.Fatalf("store without a device key answered %d", code)
	}

	// Limits and shapes.
	push := func(content map[string]any) int {
		code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
			"deviceKey": phone.deviceKey, "title": "x", "body": "y", "content": content,
		})
		return code
	}
	shapes := []struct {
		content map[string]any
		want    int
	}{
		{map[string]any{"kind": "markdown", "markdown": strings.Repeat("长", 2000)}, 413},
		{map[string]any{"kind": "pdf", "pdf": "x"}, 400},
		{map[string]any{"kind": "package", "package": base64.StdEncoding.EncodeToString([]byte("not a zip"))}, 400},
		{map[string]any{"kind": "package", "package": pkg, "entry": "../secret.html"}, 400},
		{map[string]any{"kind": "markdown", "markdown": "a", "html": "b"}, 400},
		{map[string]any{"kind": "markdown"}, 400},
		{map[string]any{"kind": "text", "text": "a"}, 400},
	}
	for _, shape := range shapes {
		if got := push(shape.content); got != shape.want {
			t.Errorf("content %v answered %d, want %d", shape.content, got, shape.want)
		}
	}
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "x", "body": "y",
		"content": map[string]any{"kind": "markdown", "markdown": "a"}, "contentRef": storedRef["id"],
	}); code != http.StatusBadRequest {
		t.Fatalf("content and contentRef together answered %d", code)
	}
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "x", "body": "y", "contentRef": strings.Repeat("z", 22),
	}); code != http.StatusNotFound {
		t.Fatalf("an unknown reference answered %d", code)
	}
	// JSON null means absent.
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "x", "body": "y", "content": nil, "contentRef": nil,
	}); code != http.StatusOK {
		t.Fatalf("a null content answered %d", code)
	}
	// An envelope takes the reference inside itself, never beside it.
	now := time.Now().Unix()
	envelopeJSON, _ = json.Marshal(envelope{Schema: envelopeSchema, MessageID: "sealed-here", CreatedAt: now - 1, ExpiresAt: now + 60,
		EphemeralPublicKey: phone.public, Ciphertext: "opaque"})
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "drelEnvelope": base64.RawURLEncoding.EncodeToString(envelopeJSON), "contentRef": storedRef["id"],
	}); code != http.StatusBadRequest {
		t.Fatalf("an envelope beside a reference answered %d", code)
	}
	// The Bark surface builds one notification; it refuses what it would drop.
	if code, _ := contentRequest(t, h, http.MethodPost, "/"+phone.deviceKey, map[string]any{
		"title": "x", "body": "y", "content": map[string]any{"kind": "markdown", "markdown": "a"},
	}); code != http.StatusBadRequest {
		t.Fatalf("a Bark POST with content answered %d", code)
	}

	// A notification Apple did not take leaves no content behind.
	apple.answers = []int{http.StatusGone}
	if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": phone.deviceKey, "title": "x", "body": "y", "content": map[string]any{"kind": "markdown", "markdown": "不会送达"},
	}); code != http.StatusBadGateway {
		t.Fatalf("a refused notification answered %d", code)
	}
	if code, _ := fetchContent(t, h, apple.last(t)["contentRef"].(map[string]any), phone.reader); code != http.StatusNotFound {
		t.Fatalf("the content of a refused notification is still there: %d", code)
	}

	// The total cap evicts the oldest first: three small ones stored above,
	// then three envelopes of about 4000 bytes each under an 11000-byte cap,
	// leave the last two.
	var ids []string
	for i := 0; i < 3; i++ {
		if code, _ := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
			"deviceKey": phone.deviceKey, "title": "cap", "body": "b",
			"content": map[string]any{"kind": "markdown", "markdown": strings.Repeat("a", 2000) + fmt.Sprint(i)},
		}); code != http.StatusOK {
			t.Fatalf("cap push %d returned %d", i, code)
		}
		ids = append(ids, apple.last(t)["contentRef"].(map[string]any)["id"].(string))
	}
	var remaining []int
	for _, ref := range []map[string]any{ref, packageRef, storedRef, {"path": contentPathPrefix + ids[0]}, {"path": contentPathPrefix + ids[1]}, {"path": contentPathPrefix + ids[2]}} {
		code, _ := fetchContent(t, h, ref, phone.reader)
		remaining = append(remaining, code)
	}
	if fmt.Sprint(remaining) != "[404 404 404 404 200 200]" {
		t.Fatalf("eviction left %v", remaining)
	}

	// Revoking the pairing deletes its content.
	if code, _ := contentRequest(t, h, http.MethodPost, "/unregister", map[string]any{
		"deviceToken": "token-" + phone.deviceKey, "key": phone.deviceKey,
	}); code != http.StatusOK {
		t.Fatalf("unregister returned %d", code)
	}
	if code, _ := contentRequest(t, h, http.MethodGet, contentPathPrefix+ids[2]+"?reader="+phone.reader, nil); code != http.StatusUnauthorized {
		t.Fatalf("a revoked reader token still works: %d", code)
	}
	// A pairing that predates stored content has no reader token and is told so.
	legacy := registration{DeviceToken: "token-legacy", DeviceKey: "phone-legacy", EncryptionPublicKey: phone.public}
	if err := s.store.register(legacy); err != nil {
		t.Fatal(err)
	}
	if code, body := contentRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": "phone-legacy", "title": "x", "body": "y", "content": map[string]any{"kind": "markdown", "markdown": "a"},
	}); code != http.StatusConflict || !strings.Contains(body["error"].(string), "pair the phone again") {
		t.Fatalf("a pairing without a reader token answered %d: %#v", code, body)
	}
	if code, _ := contentRequest(t, h, http.MethodPost, "/self-hosted/content", map[string]any{
		"deviceKey": "phone-legacy", "content": map[string]any{"kind": "markdown", "markdown": "a"},
	}); code != http.StatusConflict {
		t.Fatalf("store for a pairing without a reader token answered %d", code)
	}
}

func TestStoredContentSurvivesARestartAndCollects(t *testing.T) {
	dir := t.TempDir()
	first, err := newContentStore(dir, contentLimits{})
	if err != nil {
		t.Fatal(err)
	}
	private, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	publicKey := base64.RawURLEncoding.EncodeToString(private.PublicKey().Bytes())
	prepared, err := prepareContent(json.RawMessage(`{"kind":"markdown","markdown":"# kept"}`), first.limits)
	if err != nil {
		t.Fatal(err)
	}
	envelope, err := sealContent(publicKey, prepared.payload, prepared.id, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := first.put("phone", prepared, envelope, time.Now()); err != nil {
		t.Fatal(err)
	}
	// A crash between the envelope and the index leaves an orphan behind.
	if err := os.WriteFile(filepath.Join(dir, "content", strings.Repeat("q", 22)+contentEnvelopeFile), []byte("orphan"), 0600); err != nil {
		t.Fatal(err)
	}

	second, err := newContentStore(dir, contentLimits{})
	if err != nil {
		t.Fatal(err)
	}
	got, ok := second.fetch(prepared.id, "phone", time.Now())
	if !ok || got != envelope {
		t.Fatalf("the content did not survive the restart (found %v)", ok)
	}
	if _, err := os.Stat(filepath.Join(dir, "content", strings.Repeat("q", 22)+contentEnvelopeFile)); !os.IsNotExist(err) {
		t.Fatalf("the orphan envelope is still there: %v", err)
	}
	if second.items[prepared.id].FetchedAt == 0 {
		t.Fatal("the fetch was not recorded")
	}

	// Retention: a push older than the retention is dropped at the next write,
	// and so is content the phone fetched more than a week ago.
	old := prepared
	old.id, old.payload = strings.Repeat("b", 22), []byte(`{"schema":"drel.content.v1","kind":"markdown","markdown":"old","messageId":"bbbbbbbbbbbbbbbbbbbbbb"}`)
	oldEnvelope, err := sealContent(publicKey, old.payload, old.id, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := second.put("phone", old, oldEnvelope, time.Now().Add(-31*24*time.Hour)); err != nil {
		t.Fatal(err)
	}
	fetched := prepared
	fetched.id, fetched.payload = strings.Repeat("c", 22), []byte(`{"schema":"drel.content.v1","kind":"markdown","markdown":"fetched","messageId":"cccccccccccccccccccc"}`)
	fetchedEnvelope, err := sealContent(publicKey, fetched.payload, fetched.id, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := second.put("phone", fetched, fetchedEnvelope, time.Now().Add(-8*24*time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, ok := second.fetch(fetched.id, "phone", time.Now().Add(-8*24*time.Hour)); !ok {
		t.Fatal("setup fetch failed")
	}
	// Any later write collects.
	fresh, err := prepareContent(json.RawMessage(`{"kind":"markdown","markdown":"fresh"}`), second.limits)
	if err != nil {
		t.Fatal(err)
	}
	freshEnvelope, err := sealContent(publicKey, fresh.payload, fresh.id, time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := second.put("phone", fresh, freshEnvelope, time.Now()); err != nil {
		t.Fatal(err)
	}
	if _, ok := second.reference(old.id, "phone"); ok {
		t.Fatal("content past its retention is still referenced")
	}
	if _, ok := second.reference(fetched.id, "phone"); ok {
		t.Fatal("content fetched more than a week ago is still referenced")
	}
	if _, ok := second.reference(prepared.id, "phone"); !ok {
		t.Fatal("fresh content was collected")
	}
	for _, gone := range []string{old.id, fetched.id} {
		if _, err := os.Stat(filepath.Join(dir, "content", gone+contentEnvelopeFile)); !os.IsNotExist(err) {
			t.Fatalf("collected content %s is still on disk: %v", gone, err)
		}
	}
	// An index entry whose file is gone is dropped at startup.
	if err := os.Remove(filepath.Join(dir, "content", prepared.id+contentEnvelopeFile)); err != nil {
		t.Fatal(err)
	}
	third, err := newContentStore(dir, contentLimits{})
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := third.reference(prepared.id, "phone"); ok {
		t.Fatal("a record without its envelope survived the restart")
	}
}

func TestContentLimitsClampWhatTheEnvironmentSays(t *testing.T) {
	defaults := contentLimits{}.withDefaults()
	if defaults.MaxBytes != 64<<20 || defaults.MaxTotalBytes != 1<<30 || defaults.RetentionDays != 30 || defaults.FetchedDays != 7 {
		t.Fatalf("defaults: %+v", defaults)
	}
	// Below the floor falls back to the default (a zero must not switch the cap off);
	// above the ceiling is clamped, not refused.
	odd := contentLimits{MaxBytes: 10, MaxTotalBytes: 1 << 40, RetentionDays: 9000, FetchedDays: -3}.withDefaults()
	if odd.MaxBytes != 64<<20 || odd.MaxTotalBytes != 64<<30 || odd.RetentionDays != 365 || odd.FetchedDays != 7 {
		t.Fatalf("clamped: %+v", odd)
	}
	t.Setenv("DREL_CONTENT_MAX_BYTES", "2048")
	t.Setenv("DREL_CONTENT_MAX_TOTAL_BYTES", "not-a-number")
	t.Setenv("DREL_CONTENT_RETENTION_DAYS", " 2 ")
	if got := loadContentLimits(); got.MaxBytes != 2048 || got.MaxTotalBytes != 1<<30 || got.RetentionDays != 2 {
		t.Fatalf("from environment: %+v", got)
	}
}

// The same envelope, sealed here, opens in Node's WebCrypto with the
// documented algorithm — the implementation the Cloudflare gateway and the
// Node sender share — and one sealed there opens here. Skipped without node.
func TestContentEnvelopeInteroperatesWithNode(t *testing.T) {
	node, err := exec.LookPath("node")
	if err != nil {
		t.Skip("node is not installed")
	}
	private, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	jwk := func(priv *ecdh.PrivateKey) map[string]string {
		return map[string]string{"kty": "OKP", "crv": "X25519",
			"d": base64.RawURLEncoding.EncodeToString(priv.Bytes()),
			"x": base64.RawURLEncoding.EncodeToString(priv.PublicKey().Bytes())}
	}
	run := func(input map[string]any) string {
		t.Helper()
		cmd := exec.Command(node, "-e", nodeEnvelopeScript)
		encoded, _ := json.Marshal(input)
		cmd.Stdin = bytes.NewReader(encoded)
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("node: %v\n%s", err, out)
		}
		return strings.TrimSpace(string(out))
	}
	publicKey := base64.RawURLEncoding.EncodeToString(private.PublicKey().Bytes())

	// Sealed here, opened there. The text carries an escaped newline, as a
	// markdown report would.
	plain := `{"schema":"drel.content.v1","kind":"markdown","markdown":"# 周报` + strings.Repeat(`\n正文`, 300) + `","messageId":"abcdefghijklmnopqrstuv"}`
	envelope, err := sealContent(publicKey, []byte(plain), "abcdefghijklmnopqrstuv", 30*24*time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if got := run(map[string]any{"op": "open", "privateKey": jwk(private), "envelope": envelope}); got != plain {
		t.Fatalf("Node decrypted something else: %q", got)
	}
	// Sealed there, opened here.
	fromNode := run(map[string]any{"op": "seal", "publicKey": publicKey, "plain": plain, "messageID": "abcdefghijklmnopqrstuv", "lifetime": 30 * 86400})
	payload, got := openEnvelope(t, private, fromNode)
	if string(got) != plain || payload["messageId"] != "abcdefghijklmnopqrstuv" {
		t.Fatalf("the relay's phone-side open did not reproduce Node's plaintext: %q", got)
	}
}

// nodeEnvelopeScript opens and seals one envelope exactly as
// docs/api/drel-selfhosted-push.md describes it, with WebCrypto only.
const nodeEnvelopeScript = `
(async () => {
  const input = JSON.parse(await new Promise((resolve, reject) => {
    let text = ""; process.stdin.setEncoding("utf8");
    process.stdin.on("data", chunk => text += chunk); process.stdin.on("end", () => resolve(text)); process.stdin.on("error", reject);
  }));
  const b64 = bytes => Buffer.from(bytes).toString("base64url");
  const unb64 = text => Buffer.from(text, "base64url");
  const utf8 = new TextEncoder();
  const derive = async (secret, context) => {
    const material = await crypto.subtle.importKey("raw", secret, "HKDF", false, ["deriveKey"]);
    return crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: utf8.encode(context) }, material, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  };
  if (input.op === "open") {
    const e = JSON.parse(unb64(input.envelope));
    const priv = await crypto.subtle.importKey("jwk", input.privateKey, { name: "X25519" }, false, ["deriveBits"]);
    const pub = await crypto.subtle.importKey("raw", unb64(e.ephemeralPublicKey), { name: "X25519" }, false, []);
    const secret = await crypto.subtle.deriveBits({ name: "X25519", public: pub }, priv, 256);
    const key = await derive(secret, [e.schema, e.messageID, e.createdAt, e.expiresAt].join("|"));
    const data = unb64(e.ciphertext);
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: data.subarray(0, 12) }, key, data.subarray(12));
    process.stdout.write(new TextDecoder().decode(plain));
    return;
  }
  const pair = await crypto.subtle.generateKey("X25519", true, ["deriveBits"]);
  const recipient = await crypto.subtle.importKey("raw", unb64(input.publicKey), { name: "X25519" }, false, []);
  const secret = await crypto.subtle.deriveBits({ name: "X25519", public: recipient }, pair.privateKey, 256);
  const createdAt = Math.floor(Date.now() / 1000), expiresAt = createdAt + input.lifetime;
  const key = await derive(secret, ["drel.push-envelope.v1", input.messageID, createdAt, expiresAt].join("|"));
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, utf8.encode(input.plain));
  process.stdout.write(b64(utf8.encode(JSON.stringify({
    schema: "drel.push-envelope.v1", messageID: input.messageID, createdAt, expiresAt,
    ephemeralPublicKey: b64(await crypto.subtle.exportKey("raw", pair.publicKey)), ciphertext: b64(Buffer.concat([Buffer.from(iv), Buffer.from(encrypted)]))
  }))));
})().catch(error => { console.error(error); process.exit(1); });
`
