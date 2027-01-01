package main

// Stored push content (ADR-0008): sealed to the phone's key, kept on this
// host, fetched by reference when the message is opened. content.js in
// infra/cloudflare/drel-private is the Cloudflare twin of this file and the
// two answer the same contract (docs/api/drel-selfhosted-push.md).

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	contentSchema       = "drel.content.v1"
	contentPathPrefix   = "/api/v1/content/"
	contentIndexFile    = "content-index.json"
	contentEnvelopeFile = ".env"
)

var (
	contentIDPattern = regexp.MustCompile(`^[\w-]{22}$`)
	contentEntryPath = regexp.MustCompile(`^[\w.-]+(?:/[\w.-]+)*\.html$`)
	contentKinds     = map[string]string{"markdown": "markdown", "html": "html", "package": "package"}
)

type contentLimits struct {
	MaxBytes      int64 // one content before sealing
	MaxTotalBytes int64 // everything on this host, oldest evicted first
	RetentionDays int   // kept until the phone fetches it
	FetchedDays   int   // kept after the phone fetched it
}

// withDefaults fills what a config left out and clamps what it set outside
// the supported range, so a typo in the environment cannot switch the cap off.
func (l contentLimits) withDefaults() contentLimits {
	clampBytes := func(v, fallback, min, max int64) int64 {
		if v < min {
			return fallback
		}
		if v > max {
			return max
		}
		return v
	}
	clampDays := func(v, fallback int) int {
		if v < 1 {
			return fallback
		}
		if v > 365 {
			return 365
		}
		return v
	}
	return contentLimits{
		MaxBytes:      clampBytes(l.MaxBytes, 64<<20, 1<<10, 256<<20),
		MaxTotalBytes: clampBytes(l.MaxTotalBytes, 1<<30, 1<<10, 64<<30),
		RetentionDays: clampDays(l.RetentionDays, 30),
		FetchedDays:   clampDays(l.FetchedDays, 7),
	}
}

func loadContentLimits() contentLimits {
	number := func(name string) int64 {
		v, err := strconv.ParseInt(strings.TrimSpace(os.Getenv(name)), 10, 64)
		if err != nil {
			return 0
		}
		return v
	}
	return contentLimits{
		MaxBytes:      number("DREL_CONTENT_MAX_BYTES"),
		MaxTotalBytes: number("DREL_CONTENT_MAX_TOTAL_BYTES"),
		RetentionDays: int(number("DREL_CONTENT_RETENTION_DAYS")),
		FetchedDays:   int(number("DREL_CONTENT_FETCHED_RETENTION_DAYS")),
	}.withDefaults()
}

// httpError carries the status a handler answers with.
type httpError struct {
	status  int
	message string
}

func (e *httpError) Error() string { return e.message }

func contentFail(status int, message string) *httpError {
	return &httpError{status: status, message: message}
}

// contentReference is what the notification carries in place of the text.
type contentReference struct {
	ID     string `json:"id"`
	Path   string `json:"path"`
	Kind   string `json:"kind"`
	Bytes  int64  `json:"bytes"`
	SHA256 string `json:"sha256"`
}

// contentPayload is sealed inside the envelope. Field order is the wire
// order, so bytes and sha256 mean the same bytes the phone decrypts.
type contentPayload struct {
	Schema    string `json:"schema"`
	Kind      string `json:"kind"`
	Markdown  string `json:"markdown,omitempty"`
	HTML      string `json:"html,omitempty"`
	Package   string `json:"package,omitempty"`
	Entry     string `json:"entry,omitempty"`
	MessageID string `json:"messageId"`
}

type preparedContent struct {
	id      string
	kind    string
	payload []byte
	sha256  string
}

func contentBase64Bytes(value string) ([]byte, error) {
	std := strings.ReplaceAll(strings.ReplaceAll(value, "-", "+"), "_", "/")
	return base64.StdEncoding.DecodeString(std + strings.Repeat("=", (4-len(std)%4)%4))
}

// prepareContent validates the sender's content and returns what will be
// sealed: the payload bytes, their digest and the id they are stored under.
func prepareContent(raw json.RawMessage, limits contentLimits) (preparedContent, error) {
	bad := func(message string) (preparedContent, error) {
		return preparedContent{}, contentFail(400, message)
	}
	if len(raw) == 0 || bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
		return bad("Expected a content object")
	}
	var fields map[string]json.RawMessage
	if json.Unmarshal(raw, &fields) != nil || fields == nil {
		return bad("Expected a content object")
	}
	var kind string
	if json.Unmarshal(fields["kind"], &kind) != nil {
		return bad("content.kind must be markdown, html or package")
	}
	field, ok := contentKinds[kind]
	if !ok {
		return bad("content.kind must be markdown, html or package")
	}
	for name := range fields {
		if name != "kind" && name != field && !(kind == "package" && name == "entry") {
			return bad("Unexpected field in content")
		}
	}
	var text string
	if json.Unmarshal(fields[field], &text) != nil || text == "" {
		return bad("content." + field + " must be a nonempty string")
	}
	idRaw := make([]byte, 16)
	if _, err := rand.Read(idRaw); err != nil {
		return preparedContent{}, err
	}
	id := base64.RawURLEncoding.EncodeToString(idRaw)
	payload := contentPayload{Schema: contentSchema, Kind: kind, MessageID: id}
	switch kind {
	case "package":
		// The phone unpacks and checks every entry; here only the shape is known.
		zip, err := contentBase64Bytes(text)
		if err != nil || len(zip) < 4 || zip[0] != 0x50 || zip[1] != 0x4b {
			return bad("content.package must be base64 zip data")
		}
		payload.Package, payload.Entry = text, "index.html"
		if entry, present := fields["entry"]; present {
			if json.Unmarshal(entry, &payload.Entry) != nil || !contentEntryPath.MatchString(payload.Entry) || strings.Contains(payload.Entry, "..") {
				return bad("content.entry must be a relative .html path")
			}
		}
	default:
		if kind == "markdown" {
			payload.Markdown = text
		} else {
			payload.HTML = text
		}
	}
	var out bytes.Buffer
	encoder := json.NewEncoder(&out)
	// The phone hashes the bytes it decrypts; keep them as the Cloudflare
	// gateway writes them, without Go's HTML escaping.
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(payload); err != nil {
		return preparedContent{}, err
	}
	plain := bytes.TrimSuffix(out.Bytes(), []byte("\n"))
	if int64(len(plain)) > limits.MaxBytes {
		return preparedContent{}, contentFail(413, "Content exceeds DREL_CONTENT_MAX_BYTES")
	}
	sum := sha256.Sum256(plain)
	return preparedContent{id: id, kind: kind, payload: plain, sha256: hex.EncodeToString(sum[:])}, nil
}

// parseContentRef accepts the reference as the id or as the object a store
// call returned.
func parseContentRef(raw json.RawMessage) (string, bool) {
	if len(raw) == 0 || bytes.Equal(bytes.TrimSpace(raw), []byte("null")) {
		return "", false
	}
	var id string
	if json.Unmarshal(raw, &id) == nil {
		return id, true
	}
	var ref struct {
		ID string `json:"id"`
	}
	if json.Unmarshal(raw, &ref) == nil && ref.ID != "" {
		return ref.ID, true
	}
	return "", false
}

// contentEnvelope is sealed with the same format as a notification
// (drel.push-envelope.v1); only the lifetime is the retention period.
func sealContent(publicKey string, plain []byte, messageID string, lifetime time.Duration) (string, error) {
	raw, err := base64.RawURLEncoding.DecodeString(publicKey)
	if err != nil || len(raw) != 32 {
		return "", errors.New("recipient has no usable encryption public key")
	}
	recipient, err := ecdh.X25519().NewPublicKey(raw)
	if err != nil {
		return "", errors.New("recipient has no usable encryption public key")
	}
	ephemeral, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return "", err
	}
	shared, err := ephemeral.ECDH(recipient)
	if err != nil {
		return "", errors.New("recipient has no usable encryption public key")
	}
	createdAt := time.Now().Unix()
	expiresAt := createdAt + int64(lifetime/time.Second)
	info := []byte(strings.Join([]string{envelopeSchema, messageID, strconv.FormatInt(createdAt, 10), strconv.FormatInt(expiresAt, 10)}, "|"))
	key := hkdfSHA256(shared, info, 32)
	block, err := aes.NewCipher(key)
	if err != nil {
		return "", err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}
	sealed := gcm.Seal(nonce, nonce, plain, nil)
	encoded, err := json.Marshal(envelope{
		Schema: envelopeSchema, MessageID: messageID, CreatedAt: createdAt, ExpiresAt: expiresAt,
		EphemeralPublicKey: base64.RawURLEncoding.EncodeToString(ephemeral.PublicKey().Bytes()),
		Ciphertext:         base64.RawURLEncoding.EncodeToString(sealed),
	})
	if err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(encoded), nil
}

// hkdfSHA256 is HKDF (RFC 5869) with an empty salt, as the envelope's
// `sharedInfo` is defined; the standard library has no HKDF.
func hkdfSHA256(secret, info []byte, length int) []byte {
	hash := sha256.New
	extract := hmac.New(hash, make([]byte, hash().Size()))
	extract.Write(secret)
	prk := extract.Sum(nil)
	var out, block []byte
	for i := byte(1); len(out) < length; i++ {
		mac := hmac.New(hash, prk)
		mac.Write(block)
		mac.Write(info)
		mac.Write([]byte{i})
		block = mac.Sum(nil)
		out = append(out, block...)
	}
	return out[:length]
}

type contentRecord struct {
	ID            string `json:"id"`
	Device        string `json:"device"`
	Kind          string `json:"kind"`
	Bytes         int64  `json:"bytes"`
	SHA256        string `json:"sha256"`
	EnvelopeBytes int64  `json:"envelopeBytes"`
	CreatedAt     int64  `json:"createdAt"` // milliseconds: several pushes can land in one second
	FetchedAt     int64  `json:"fetchedAt,omitempty"`
}

// contentStore keeps one sealed envelope per file under <dataDir>/content and
// the records in content-index.json, so a restart reads the index only.
type contentStore struct {
	mu     sync.Mutex
	dir    string
	index  string
	items  map[string]contentRecord
	limits contentLimits
}

func newContentStore(dataDir string, limits contentLimits) (*contentStore, error) {
	cs := &contentStore{
		dir:    filepath.Join(dataDir, "content"),
		index:  filepath.Join(dataDir, contentIndexFile),
		items:  map[string]contentRecord{},
		limits: limits.withDefaults(),
	}
	if err := os.MkdirAll(cs.dir, 0700); err != nil {
		return nil, err
	}
	if data, err := os.ReadFile(cs.index); err == nil {
		var list []contentRecord
		if err := json.Unmarshal(data, &list); err != nil {
			return nil, fmt.Errorf("read content index: %w", err)
		}
		for _, item := range list {
			if contentIDPattern.MatchString(item.ID) {
				cs.items[item.ID] = item
			}
		}
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	// A crash between the envelope and the index leaves a file nothing points
	// at; a record whose file is gone is worth nothing.
	entries, err := os.ReadDir(cs.dir)
	if err != nil {
		return nil, err
	}
	for _, entry := range entries {
		id := strings.TrimSuffix(entry.Name(), contentEnvelopeFile)
		if !entry.Type().IsRegular() || id == entry.Name() {
			continue
		}
		if _, ok := cs.items[id]; !ok {
			_ = os.Remove(filepath.Join(cs.dir, entry.Name()))
		}
	}
	for id := range cs.items {
		if _, err := os.Stat(cs.envelopePath(id)); err != nil {
			delete(cs.items, id)
		}
	}
	return cs, nil
}

func (cs *contentStore) envelopePath(id string) string {
	return filepath.Join(cs.dir, id+contentEnvelopeFile)
}

func (cs *contentStore) writeAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// put writes the envelope, then the record; the oldest content goes first
// when the total is over its cap. Returns the reference the notification
// carries.
func (cs *contentStore) put(device string, p preparedContent, envelope string, now time.Time) (contentReference, error) {
	cs.mu.Lock()
	defer cs.mu.Unlock()
	record := contentRecord{
		ID: p.id, Device: device, Kind: p.kind, Bytes: int64(len(p.payload)), SHA256: p.sha256,
		EnvelopeBytes: int64(len(envelope)), CreatedAt: now.UnixMilli(),
	}
	if err := cs.writeAtomic(cs.envelopePath(p.id), []byte(envelope)); err != nil {
		return contentReference{}, err
	}
	cs.items[p.id] = record
	if err := cs.persistLocked(); err != nil {
		delete(cs.items, p.id)
		_ = os.Remove(cs.envelopePath(p.id))
		return contentReference{}, err
	}
	cs.collectLocked(now)
	return referenceOf(record), nil
}

func referenceOf(r contentRecord) contentReference {
	return contentReference{ID: r.ID, Path: contentPathPrefix + r.ID, Kind: r.Kind, Bytes: r.Bytes, SHA256: r.SHA256}
}

// reference must belong to this device, or a push would carry a path to
// somebody else's content.
func (cs *contentStore) reference(id, device string) (contentReference, bool) {
	cs.mu.Lock()
	defer cs.mu.Unlock()
	r, ok := cs.items[id]
	if !ok || r.Device != device {
		return contentReference{}, false
	}
	return referenceOf(r), true
}

// fetch marks the content fetched and hands back the envelope; false when it
// does not exist or belongs to another device.
func (cs *contentStore) fetch(id, device string, now time.Time) (string, bool) {
	cs.mu.Lock()
	defer cs.mu.Unlock()
	r, ok := cs.items[id]
	if !ok || r.Device != device {
		return "", false
	}
	data, err := os.ReadFile(cs.envelopePath(id))
	if err != nil {
		return "", false
	}
	if r.FetchedAt == 0 {
		r.FetchedAt = now.UnixMilli()
		cs.items[id] = r
		_ = cs.persistLocked()
	}
	return string(data), true
}

func (cs *contentStore) remove(id string) {
	cs.mu.Lock()
	defer cs.mu.Unlock()
	cs.removeLocked(id)
	_ = cs.persistLocked()
}

func (cs *contentStore) removeLocked(id string) {
	delete(cs.items, id)
	_ = os.Remove(cs.envelopePath(id))
}

func (cs *contentStore) removeDevice(device string) {
	cs.mu.Lock()
	defer cs.mu.Unlock()
	changed := false
	for id, r := range cs.items {
		if r.Device == device {
			cs.removeLocked(id)
			changed = true
		}
	}
	if changed {
		_ = cs.persistLocked()
	}
}

// collectLocked drops what is past its retention, then the oldest until the
// total fits.
func (cs *contentStore) collectLocked(now time.Time) {
	until := now.Add(-time.Duration(cs.limits.RetentionDays) * 24 * time.Hour).UnixMilli()
	after := now.Add(-time.Duration(cs.limits.FetchedDays) * 24 * time.Hour).UnixMilli()
	var total int64
	var oldest []contentRecord
	changed := false
	for id, r := range cs.items {
		if r.CreatedAt < until || (r.FetchedAt != 0 && r.FetchedAt < after) {
			cs.removeLocked(id)
			changed = true
			continue
		}
		total += r.EnvelopeBytes
		oldest = append(oldest, r)
	}
	if total > cs.limits.MaxTotalBytes {
		sort.Slice(oldest, func(i, j int) bool {
			if oldest[i].CreatedAt != oldest[j].CreatedAt {
				return oldest[i].CreatedAt < oldest[j].CreatedAt
			}
			return oldest[i].ID < oldest[j].ID
		})
		for _, r := range oldest {
			cs.removeLocked(r.ID)
			changed = true
			total -= r.EnvelopeBytes
			if total <= cs.limits.MaxTotalBytes {
				break
			}
		}
	}
	if changed {
		_ = cs.persistLocked()
	}
}

func (cs *contentStore) persistLocked() error {
	list := make([]contentRecord, 0, len(cs.items))
	for _, r := range cs.items {
		list = append(list, r)
	}
	sort.Slice(list, func(i, j int) bool {
		if list[i].CreatedAt != list[j].CreatedAt {
			return list[i].CreatedAt < list[j].CreatedAt
		}
		return list[i].ID < list[j].ID
	})
	data, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	return cs.writeAtomic(cs.index, data)
}

// bodyLimit is the largest JSON body a push with content may have: the
// content is base64 or UTF-8 inside it, and a little wraps around.
func (cs *contentStore) bodyLimit() int64 {
	return cs.limits.MaxBytes*2 + 16384
}

// storeContent seals to the device and keeps the envelope. The device needs a
// reader token: without one the phone could never fetch what is stored.
func (s *server) storeContent(recipient registration, raw json.RawMessage) (contentReference, *httpError) {
	if s.content == nil {
		return contentReference{}, contentFail(http.StatusServiceUnavailable, "Stored content is not configured")
	}
	if recipient.Reader == "" {
		return contentReference{}, contentFail(http.StatusConflict, "This pairing predates stored content; pair the phone again")
	}
	prepared, err := prepareContent(raw, s.content.limits)
	if err != nil {
		return contentReference{}, err.(*httpError)
	}
	envelope, err := sealContent(recipient.EncryptionPublicKey, prepared.payload, prepared.id, time.Duration(s.content.limits.RetentionDays)*24*time.Hour)
	if err != nil {
		return contentReference{}, contentFail(http.StatusInternalServerError, "Content could not be sealed")
	}
	ref, err := s.content.put(recipient.DeviceKey, prepared, envelope, time.Now())
	if err != nil {
		log.Printf("stored content could not be written: %v", err)
		return contentReference{}, contentFail(http.StatusInternalServerError, "Content could not be stored")
	}
	return ref, nil
}

// decodeJSONLimit is decodeJSON for bodies that may carry content.
func decodeJSONLimit(w http.ResponseWriter, r *http.Request, v any, limit int64) error {
	r.Body = http.MaxBytesReader(w, r.Body, limit)
	defer r.Body.Close()
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	err := d.Decode(v)
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		return contentFail(413, "Request body too large")
	}
	return err
}
