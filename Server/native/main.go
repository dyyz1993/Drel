// Drel's native self-hosted push relay.  It is deliberately dependency-free
// so the target machine needs neither Docker nor a Swift toolchain.
package main

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/x509"
	_ "embed"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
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
	envelopeSchema = "drel.push-envelope.v1"
	// 2026-10-24: add the /self-hosted/pair QR pairing page.
	// 2026-12-14: POST /<key> takes a form or JSON body; add the MCP surface
	// (/mcp, /mcp/<key>) with the Bark-shaped `notify` tool.
	// 2026-12-25: POST /push/<key> reads as the Bark surface (key in the path).
	// 2026-12-31: stored content (ADR-0008): POST /push takes `content`, the
	// notification carries a contentRef, GET /api/v1/content/{id} serves it.
	serverVersion = "2026.12.31-go-stored-content"
)

// qrcode-generator 1.4.4 (MIT) renders the pairing code client-side without
// taking a Go module dependency for one page.
//
//go:embed qr.min.js
var qrLibraryJS string

type config struct {
	ListenAddr        string
	PublicURL         string
	Name              string
	DataDir           string
	APNSKeyID         string
	APNSTeamID        string
	APNSKey           string
	APNSTopic         string
	APNSEnv           string
	APNSTokenURL      string
	GatewayID         string
	GatewayName       string
	GatewayPublicURL  string
	GatewayKeyID      string
	GatewayPrivateKey string
	AdminAPIKey       string
	Content           contentLimits
}

type registration struct {
	DeviceToken         string `json:"deviceToken"`
	DeviceKey           string `json:"deviceKey"`
	EncryptionPublicKey string `json:"encryptionPublicKey"`
	Platform            string `json:"platform,omitempty"`
	AppVersion          string `json:"appVersion,omitempty"`
	// SourceChannel is assigned by this relay from its own public URL. It is
	// never accepted from a sender and exists only for Drel's local inbox view.
	SourceChannel string `json:"sourceChannel,omitempty"`
	// Reader fetches this device's stored content (ADR-0008). Issued at
	// registration and shown to the phone nowhere but the registration answer.
	Reader string `json:"reader,omitempty"`
}

type pairing struct{ Expiry time.Time }
type rateBucket struct {
	Started time.Time
	Count   int
}

type store struct {
	mu            sync.Mutex
	registrations map[string]registration
	pairings      map[string]pairing
	rates         map[string]rateBucket
	dataFile      string
}

func newStore(dataDir string) (*store, error) {
	if err := os.MkdirAll(dataDir, 0700); err != nil {
		return nil, err
	}
	s := &store{registrations: map[string]registration{}, pairings: map[string]pairing{}, rates: map[string]rateBucket{}, dataFile: filepath.Join(dataDir, "drel-registrations.json")}
	if data, err := os.ReadFile(s.dataFile); err == nil {
		if err := json.Unmarshal(data, &s.registrations); err != nil {
			return nil, fmt.Errorf("read registrations: %w", err)
		}
	}
	return s, nil
}

type gatewaySigner struct {
	id         string
	name       string
	baseURL    string
	keyID      string
	privateKey ed25519.PrivateKey
	publicKey  ed25519.PublicKey
}

type gatewayStore struct {
	mu        sync.Mutex
	manifests map[string]map[string]any
	dataFile  string
	signer    *gatewaySigner
}

func newGatewayStore(dataDir string, c config) (*gatewayStore, error) {
	if err := os.MkdirAll(dataDir, 0700); err != nil {
		return nil, err
	}
	gs := &gatewayStore{
		manifests: map[string]map[string]any{},
		dataFile:  filepath.Join(dataDir, "html-apps.json"),
	}
	if data, err := os.ReadFile(gs.dataFile); err == nil {
		var list []map[string]any
		if err := json.Unmarshal(data, &list); err == nil {
			for _, item := range list {
				if id, ok := item["appId"].(string); ok && id != "" {
					gs.manifests[id] = item
				}
			}
		}
	}
	if c.GatewayKeyID != "" && c.GatewayPrivateKey != "" {
		seed, err := base64.RawURLEncoding.DecodeString(c.GatewayPrivateKey)
		if err == nil && len(seed) == 32 {
			priv := ed25519.NewKeyFromSeed(seed)
			pub := priv.Public().(ed25519.PublicKey)
			baseURL := c.GatewayPublicURL
			if baseURL == "" {
				baseURL = c.PublicURL
			}
			gs.signer = &gatewaySigner{
				id:         c.GatewayID,
				name:       c.GatewayName,
				baseURL:    baseURL,
				keyID:      c.GatewayKeyID,
				privateKey: priv,
				publicKey:  pub,
			}
		} else {
			log.Printf("gateway private key invalid: must be 32-byte Base64URL seed")
		}
	}
	return gs, nil
}

func (gs *gatewayStore) signLocked(m map[string]any) (map[string]any, error) {
	if gs.signer == nil {
		return nil, errors.New("gateway signing key is not configured")
	}
	unsigned := make(map[string]any, len(m))
	for k, v := range m {
		// The phone rebuilds the signed payload from its decoded model, which
		// has no "authorization" field; signing it broke verification there.
		if k != "signature" && k != "authorization" {
			unsigned[k] = v
		}
	}
	// json.Marshal on map[string]any deterministically sorts keys in lexicographical order.
	canonical, err := json.Marshal(unsigned)
	if err != nil {
		return nil, fmt.Errorf("canonical json: %w", err)
	}
	sig := ed25519.Sign(gs.signer.privateKey, canonical)
	sigValue := base64.RawURLEncoding.EncodeToString(sig)

	signed := make(map[string]any, len(unsigned)+1)
	for k, v := range unsigned {
		signed[k] = v
	}
	// Serve the authorization block alongside the signed document; it is read
	// by the OAuth layer and is intentionally outside the signature.
	if auth, ok := m["authorization"]; ok {
		signed["authorization"] = auth
	}
	signed["signature"] = map[string]any{
		"algorithm": "ed25519",
		"keyId":     gs.signer.keyID,
		"value":     sigValue,
	}
	return signed, nil
}

func (gs *gatewayStore) save(m map[string]any) (map[string]any, error) {
	gs.mu.Lock()
	defer gs.mu.Unlock()

	appID, _ := m["appId"].(string)
	if appID == "" {
		return nil, errors.New("appId is required")
	}
	name, _ := m["name"].(string)
	if name == "" {
		return nil, errors.New("name is required")
	}
	startURL, _ := m["startURL"].(string)
	if startURL == "" {
		return nil, errors.New("startURL is required")
	}

	signed, err := gs.signLocked(m)
	if err != nil {
		return nil, err
	}

	previous := gs.manifests[appID]
	// Persist the unsigned document (consistent with Swift storage)
	unsigned := make(map[string]any, len(signed))
	for k, v := range signed {
		if k != "signature" {
			unsigned[k] = v
		}
	}
	gs.manifests[appID] = unsigned
	if err := gs.persistLocked(); err != nil {
		gs.manifests[appID] = previous
		return nil, err
	}
	return signed, nil
}

func (gs *gatewayStore) persistLocked() error {
	list := make([]map[string]any, 0, len(gs.manifests))
	keys := make([]string, 0, len(gs.manifests))
	for k := range gs.manifests {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		list = append(list, gs.manifests[k])
	}
	data, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(gs.dataFile, data, 0600)
}

func (gs *gatewayStore) list() ([]map[string]any, error) {
	gs.mu.Lock()
	defer gs.mu.Unlock()

	keys := make([]string, 0, len(gs.manifests))
	for k := range gs.manifests {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	res := make([]map[string]any, 0, len(keys))
	for _, k := range keys {
		item := gs.manifests[k]
		if gs.signer != nil {
			signed, err := gs.signLocked(item)
			if err != nil {
				return nil, err
			}
			res = append(res, signed)
		} else {
			res = append(res, item)
		}
	}
	return res, nil
}

func (gs *gatewayStore) get(appID string) (map[string]any, bool, error) {
	gs.mu.Lock()
	defer gs.mu.Unlock()

	item, ok := gs.manifests[appID]
	if !ok {
		return nil, false, nil
	}
	if gs.signer != nil {
		signed, err := gs.signLocked(item)
		if err != nil {
			return nil, true, err
		}
		return signed, true, nil
	}
	return item, true, nil
}

func (gs *gatewayStore) remove(appID string) bool {
	gs.mu.Lock()
	defer gs.mu.Unlock()

	if _, ok := gs.manifests[appID]; !ok {
		return false
	}
	delete(gs.manifests, appID)
	_ = gs.persistLocked()
	return true
}

func (s *store) saveLocked() error {
	data, err := json.Marshal(s.registrations)
	if err != nil {
		return err
	}
	tmp := s.dataFile + ".tmp"
	if err := os.WriteFile(tmp, data, 0600); err != nil {
		return err
	}
	return os.Rename(tmp, s.dataFile)
}

func (s *store) issue(ip string) (string, time.Time, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	for digest, ticket := range s.pairings {
		if !ticket.Expiry.After(now) {
			delete(s.pairings, digest)
		}
	}
	bucket := s.rates[ip]
	if bucket.Started.IsZero() || now.Sub(bucket.Started) >= time.Minute {
		bucket = rateBucket{Started: now}
	}
	if bucket.Count >= 6 {
		return "", time.Time{}, errors.New("pairing requests are rate limited; try again shortly")
	}
	bucket.Count++
	s.rates[ip] = bucket
	if len(s.pairings) >= 256 {
		return "", time.Time{}, errors.New("too many outstanding pairing tickets; try again shortly")
	}
	raw := make([]byte, 24)
	if _, err := rand.Read(raw); err != nil {
		return "", time.Time{}, err
	}
	token := base64.RawURLEncoding.EncodeToString(raw)
	expiry := now.Add(10 * time.Minute)
	s.pairings[digestToken(token)] = pairing{Expiry: expiry}
	return token, expiry, nil
}

func (s *store) consume(token string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	digest := digestToken(token)
	ticket, ok := s.pairings[digest]
	delete(s.pairings, digest)
	return ok && ticket.Expiry.After(time.Now())
}

func (s *store) register(r registration) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.registrations[r.DeviceKey] = r
	return s.saveLocked()
}
func (s *store) recipient(key string) (registration, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	r, ok := s.registrations[key]
	return r, ok
}

// recipientByReader finds the registration a reader token belongs to.
func (s *store) recipientByReader(reader string) (registration, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, r := range s.registrations {
		if r.Reader != "" && subtle.ConstantTimeCompare([]byte(r.Reader), []byte(reader)) == 1 {
			return r, true
		}
	}
	return registration{}, false
}
func (s *store) unregister(deviceToken, key string) (bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	r, ok := s.registrations[key]
	if !ok || r.DeviceToken != deviceToken {
		return false, nil
	}
	delete(s.registrations, key)
	return true, s.saveLocked()
}
func digestToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return fmt.Sprintf("%x", sum[:])
}

type envelope struct {
	Schema             string `json:"schema"`
	MessageID          string `json:"messageID"`
	CreatedAt          int64  `json:"createdAt"`
	ExpiresAt          int64  `json:"expiresAt"`
	EphemeralPublicKey string `json:"ephemeralPublicKey"`
	Ciphertext         string `json:"ciphertext"`
}

// pushRequest deliberately mirrors the official PushPayload contract for
// direct delivery. A self-hosted URL must not silently turn into a reduced
// API merely because it is served by the portable Go relay. Fields are kept
// typed so the APNs payload remains property-list/JSON safe for the Drel NSE.
type pushRequest struct {
	DeviceKey        string            `json:"deviceKey"`
	LegacyDeviceKey  string            `json:"device_key"`
	Schema           string            `json:"schema,omitempty"`
	Type             string            `json:"type,omitempty"`
	Title            string            `json:"title"`
	Body             string            `json:"body"`
	Subtitle         string            `json:"subtitle,omitempty"`
	Category         string            `json:"category,omitempty"`
	Markdown         string            `json:"markdown,omitempty"`
	Sound            string            `json:"sound,omitempty"`
	Badge            *int              `json:"badge,omitempty"`
	Icon             string            `json:"icon,omitempty"`
	Image            string            `json:"image,omitempty"`
	Group            string            `json:"group,omitempty"`
	ThreadID         string            `json:"threadId,omitempty"`
	URL              string            `json:"url,omitempty"`
	Copy             string            `json:"copy,omitempty"`
	IsArchive        *bool             `json:"isArchive,omitempty"`
	Level            string            `json:"level,omitempty"`
	Volume           *float64          `json:"volume,omitempty"`
	IsCall           *bool             `json:"call,omitempty"`
	AutoCopy         *bool             `json:"autoCopy,omitempty"`
	LegacyAutoCopy   *bool             `json:"automaticallyCopy,omitempty"`
	AppID            string            `json:"appId,omitempty"`
	LegacyAppID      string            `json:"appid,omitempty"`
	Route            string            `json:"route,omitempty"`
	Mode             string            `json:"mode,omitempty"`
	Display          string            `json:"display,omitempty"`
	VerificationCode string            `json:"verificationCode,omitempty"`
	ExpiresAt        string            `json:"expiresAt,omitempty"`
	TTL              *float64          `json:"ttl,omitempty"`
	ReplacementID    string            `json:"id,omitempty"`
	IsDeleted        *bool             `json:"delete,omitempty"`
	ActionState      string            `json:"actionState,omitempty"`
	State            string            `json:"state,omitempty"`
	RequestID        string            `json:"requestId,omitempty"`
	ContentType      string            `json:"contentType,omitempty"`
	QRPayload        string            `json:"qrPayload,omitempty"`
	StatePath        string            `json:"statePath,omitempty"`
	Revision         *int              `json:"revision,omitempty"`
	Params           map[string]string `json:"params,omitempty"`
	Presentation     string            `json:"presentation,omitempty"`
	Approval         map[string]any    `json:"approval,omitempty"`
	Envelope         string            `json:"drelEnvelope"`
	// Stored content (ADR-0008), only on POST /push: what to seal and keep,
	// or a reference this device already owns. Raw, so a wrong shape gets
	// its own answer instead of "invalid JSON push". A JSON null is nil.
	Content    json.RawMessage `json:"content,omitempty"`
	ContentRef json.RawMessage `json:"contentRef,omitempty"`

	// storedRef is set by the relay when it sealed content for this push; it
	// rides in the notification in place of the text.
	storedRef *contentReference
}

// presentJSON turns an absent or null member into nil.
func presentJSON(raw json.RawMessage) json.RawMessage {
	if len(raw) == 0 || strings.EqualFold(strings.TrimSpace(string(raw)), "null") {
		return nil
	}
	return raw
}

func (p *pushRequest) normalize() {
	if p.DeviceKey == "" {
		p.DeviceKey = p.LegacyDeviceKey
	}
	if p.AutoCopy == nil {
		p.AutoCopy = p.LegacyAutoCopy
	}
	if p.AppID == "" {
		p.AppID = p.LegacyAppID
	}
	if p.ActionState == "" {
		p.ActionState = p.State
	}
	if p.ContentType == "" {
		p.ContentType = p.Type
	}
	p.Content, p.ContentRef = presentJSON(p.Content), presentJSON(p.ContentRef)
}

func (p pushRequest) hasContent() bool {
	return p.Content != nil || p.ContentRef != nil
}

func (p pushRequest) hasDirectContentOrAction() bool {
	return p.Title != "" || p.Body != "" || p.Badge != nil || p.IsDeleted != nil || p.ReplacementID != ""
}

// hasOuterFields protects the opaque envelope route. No sender-controlled
// field, including a presentation mode, may accompany encrypted content.
func (p pushRequest) hasOuterFields() bool {
	return p.Schema != "" || p.Type != "" || p.Title != "" || p.Body != "" || p.Subtitle != "" ||
		p.Category != "" || p.Markdown != "" || p.Sound != "" || p.Badge != nil || p.Icon != "" ||
		p.Image != "" || p.Group != "" || p.ThreadID != "" || p.URL != "" || p.Copy != "" ||
		p.IsArchive != nil || p.Level != "" || p.Volume != nil || p.IsCall != nil || p.AutoCopy != nil ||
		p.LegacyAutoCopy != nil || p.AppID != "" || p.LegacyAppID != "" || p.Route != "" ||
		p.Mode != "" || p.Display != "" || p.VerificationCode != "" || p.ExpiresAt != "" ||
		p.TTL != nil || p.ReplacementID != "" || p.IsDeleted != nil || p.ActionState != "" ||
		p.State != "" || p.RequestID != "" || p.ContentType != "" || p.QRPayload != "" ||
		p.StatePath != "" || p.Revision != nil || len(p.Params) != 0 || p.Presentation != "" ||
		len(p.Approval) != 0 || p.hasContent()
}

func (p pushRequest) messageID() string {
	if p.ReplacementID != "" {
		return p.ReplacementID
	}
	if p.RequestID != "" {
		return p.RequestID
	}
	return newMessageID()
}

func queryBool(query url.Values, key string) *bool {
	switch strings.ToLower(query.Get(key)) {
	case "1", "true":
		value := true
		return &value
	case "0", "false":
		value := false
		return &value
	default:
		return nil
	}
}

func queryInt(query url.Values, key string) *int {
	value := query.Get(key)
	if value == "" {
		return nil
	}
	var parsed int
	if _, err := fmt.Sscan(value, &parsed); err != nil {
		return nil
	}
	return &parsed
}

func queryFloat(query url.Values, key string) *float64 {
	value := query.Get(key)
	if value == "" {
		return nil
	}
	var parsed float64
	if _, err := fmt.Sscan(value, &parsed); err != nil {
		return nil
	}
	return &parsed
}

func queryPushRequest(deviceKey string, query url.Values) pushRequest {
	markdown := query.Get("markdown")
	if markdown == "1" || strings.EqualFold(markdown, "true") {
		markdown = query.Get("body")
	}
	input := pushRequest{
		DeviceKey: deviceKey, Schema: query.Get("schema"), Type: query.Get("type"), Title: query.Get("title"), Body: query.Get("body"),
		Subtitle: query.Get("subtitle"), Category: query.Get("category"), Markdown: markdown, Sound: query.Get("sound"),
		Badge: queryInt(query, "badge"), Icon: query.Get("icon"), Image: query.Get("image"), Group: query.Get("group"),
		ThreadID: query.Get("threadId"), URL: query.Get("url"), Copy: query.Get("copy"), IsArchive: queryBool(query, "isArchive"),
		Level: query.Get("level"), Volume: queryFloat(query, "volume"), IsCall: queryBool(query, "call"),
		AutoCopy: queryBool(query, "autoCopy"), LegacyAutoCopy: queryBool(query, "automaticallyCopy"),
		AppID: query.Get("appId"), LegacyAppID: query.Get("appid"), Route: query.Get("route"), Mode: query.Get("mode"),
		Display: query.Get("display"), VerificationCode: query.Get("verificationCode"), ExpiresAt: query.Get("expiresAt"),
		TTL: queryFloat(query, "ttl"), ReplacementID: query.Get("id"), IsDeleted: queryBool(query, "delete"),
		ActionState: query.Get("actionState"), State: query.Get("state"), RequestID: query.Get("requestId"),
		ContentType: query.Get("contentType"), QRPayload: query.Get("qrPayload"), StatePath: query.Get("statePath"),
		Revision: queryInt(query, "revision"), Presentation: query.Get("presentation"),
	}
	input.normalize()
	return input
}

// mergeBarkBodyFields merges a Bark-style POST body (form-encoded or JSON)
// into input, filling only the fields the path or query left empty. It
// reports whether the request actually carried a body so barkPush can keep
// serving the discovery document for body-less bare-key requests. The path
// segments stay primary because barkPush applies them after this merge.
func mergeBarkBodyFields(r *http.Request, input *pushRequest) (bool, error) {
	if r.Method != http.MethodPost {
		return false, nil
	}
	raw, err := io.ReadAll(io.LimitReader(r.Body, 1<<20))
	if err != nil {
		return true, err
	}
	if len(strings.TrimSpace(string(raw))) == 0 {
		return false, nil
	}
	contentType := strings.ToLower(r.Header.Get("Content-Type"))
	if strings.Contains(contentType, "application/x-www-form-urlencoded") {
		values, err := url.ParseQuery(string(raw))
		if err != nil {
			return true, err
		}
		applyBarkFormFields(input, values)
		return true, nil
	}
	var fields map[string]any
	if err := json.Unmarshal(raw, &fields); err != nil {
		return true, err
	}
	if fields == nil {
		return true, errors.New("JSON body must be an object")
	}
	coerceBarkJSONFields(fields)
	normalized, err := json.Marshal(fields)
	if err != nil {
		return true, err
	}
	var decoded pushRequest
	if err := json.Unmarshal(normalized, &decoded); err != nil {
		return true, err
	}
	decoded.normalize()
	mergeBarkPushRequests(input, &decoded)
	return true, nil
}

// Bark spells booleans as "1" and numbers as bare digits, often in JSON as
// well. The relay decodes strict JSON types, so coerce both to what POST
// /push would have carried.
var barkJSONBoolFields = map[string]bool{
	"isArchive": true, "call": true, "autoCopy": true, "automaticallyCopy": true, "delete": true,
}
var barkJSONNumberFields = map[string]bool{"badge": true, "volume": true, "ttl": true, "revision": true}

func coerceBarkJSONFields(fields map[string]any) {
	for name, value := range fields {
		switch {
		case barkJSONBoolFields[name]:
			switch typed := value.(type) {
			case string:
				switch strings.ToLower(typed) {
				case "1", "true":
					fields[name] = true
				case "0", "false":
					fields[name] = false
				}
			case float64:
				switch typed {
				case 1:
					fields[name] = true
				case 0:
					fields[name] = false
				}
			}
			continue
		case barkJSONNumberFields[name]:
			if text, ok := value.(string); ok {
				if number, err := strconv.ParseFloat(text, 64); err == nil {
					fields[name] = number
				}
			}
		}
	}
}

// applyBarkFormFields mirrors queryPushRequest for form-encoded bodies,
// filling only what the path or query left empty.
func applyBarkFormFields(input *pushRequest, form url.Values) {
	fill := func(dst *string, key string) {
		if *dst == "" {
			if v := form.Get(key); v != "" {
				*dst = v
			}
		}
	}
	fill(&input.Schema, "schema")
	fill(&input.Type, "type")
	fill(&input.Title, "title")
	fill(&input.Body, "body")
	fill(&input.Subtitle, "subtitle")
	fill(&input.Category, "category")
	if input.Markdown == "" {
		markdown := form.Get("markdown")
		if markdown == "1" || strings.EqualFold(markdown, "true") {
			markdown = form.Get("body")
		}
		input.Markdown = markdown
	}
	fill(&input.Sound, "sound")
	if input.Badge == nil {
		input.Badge = queryInt(form, "badge")
	}
	fill(&input.Icon, "icon")
	fill(&input.Image, "image")
	fill(&input.Group, "group")
	fill(&input.ThreadID, "threadId")
	fill(&input.URL, "url")
	fill(&input.Copy, "copy")
	if input.IsArchive == nil {
		input.IsArchive = queryBool(form, "isArchive")
	}
	fill(&input.Level, "level")
	if input.Volume == nil {
		input.Volume = queryFloat(form, "volume")
	}
	if input.IsCall == nil {
		input.IsCall = queryBool(form, "call")
	}
	if input.AutoCopy == nil {
		input.AutoCopy = queryBool(form, "autoCopy")
	}
	if input.LegacyAutoCopy == nil {
		input.LegacyAutoCopy = queryBool(form, "automaticallyCopy")
	}
	fill(&input.AppID, "appId")
	fill(&input.LegacyAppID, "appid")
	fill(&input.Route, "route")
	fill(&input.Mode, "mode")
	fill(&input.Display, "display")
	fill(&input.VerificationCode, "verificationCode")
	fill(&input.ExpiresAt, "expiresAt")
	if input.TTL == nil {
		input.TTL = queryFloat(form, "ttl")
	}
	fill(&input.ReplacementID, "id")
	if input.IsDeleted == nil {
		input.IsDeleted = queryBool(form, "delete")
	}
	fill(&input.ActionState, "actionState")
	fill(&input.State, "state")
	fill(&input.RequestID, "requestId")
	fill(&input.ContentType, "contentType")
	fill(&input.QRPayload, "qrPayload")
	fill(&input.StatePath, "statePath")
	if input.Revision == nil {
		input.Revision = queryInt(form, "revision")
	}
	fill(&input.Presentation, "presentation")
}

// mergeBarkPushRequests merges a decoded JSON body into input the same way,
// filling only what the path or query left empty.
func mergeBarkPushRequests(input *pushRequest, fields *pushRequest) {
	fill := func(dst *string, src string) {
		if *dst == "" {
			*dst = src
		}
	}
	fill(&input.Schema, fields.Schema)
	fill(&input.Type, fields.Type)
	fill(&input.Title, fields.Title)
	fill(&input.Body, fields.Body)
	fill(&input.Subtitle, fields.Subtitle)
	fill(&input.Category, fields.Category)
	fill(&input.Markdown, fields.Markdown)
	fill(&input.Sound, fields.Sound)
	if input.Badge == nil {
		input.Badge = fields.Badge
	}
	fill(&input.Icon, fields.Icon)
	fill(&input.Image, fields.Image)
	fill(&input.Group, fields.Group)
	fill(&input.ThreadID, fields.ThreadID)
	fill(&input.URL, fields.URL)
	fill(&input.Copy, fields.Copy)
	if input.IsArchive == nil {
		input.IsArchive = fields.IsArchive
	}
	fill(&input.Level, fields.Level)
	if input.Volume == nil {
		input.Volume = fields.Volume
	}
	if input.IsCall == nil {
		input.IsCall = fields.IsCall
	}
	if input.AutoCopy == nil {
		input.AutoCopy = fields.AutoCopy
	}
	if input.LegacyAutoCopy == nil {
		input.LegacyAutoCopy = fields.LegacyAutoCopy
	}
	fill(&input.AppID, fields.AppID)
	fill(&input.LegacyAppID, fields.LegacyAppID)
	fill(&input.Route, fields.Route)
	fill(&input.Mode, fields.Mode)
	fill(&input.Display, fields.Display)
	fill(&input.VerificationCode, fields.VerificationCode)
	fill(&input.ExpiresAt, fields.ExpiresAt)
	if input.TTL == nil {
		input.TTL = fields.TTL
	}
	fill(&input.ReplacementID, fields.ReplacementID)
	if input.IsDeleted == nil {
		input.IsDeleted = fields.IsDeleted
	}
	fill(&input.ActionState, fields.ActionState)
	fill(&input.State, fields.State)
	fill(&input.RequestID, fields.RequestID)
	fill(&input.ContentType, fields.ContentType)
	fill(&input.QRPayload, fields.QRPayload)
	fill(&input.StatePath, fields.StatePath)
	if input.Revision == nil {
		input.Revision = fields.Revision
	}
	fill(&input.Presentation, fields.Presentation)
	// Carried over only so barkPush can refuse it: the Bark surface builds
	// one notification and must not drop content from it silently.
	input.Content, input.ContentRef = fields.Content, fields.ContentRef
}

type apns struct {
	cfg      config
	key      *ecdsa.PrivateKey
	client   *http.Client
	token    string
	issued   time.Time // key mode: when the provider token was signed
	expires  time.Time // token mode: when the fetched token stops working
	tokenURL string    // set: Drel hands out the provider token, this host holds no .p8 (ADR-0007)
	topic    string
	endpoint string
	mu       sync.Mutex
}

// What Drel's token service hands out: the APNs provider token the official
// service itself sends with, valid for one hour.
type tokenGrant struct {
	Schema    string `json:"schema"`
	Token     string `json:"token"`
	IssuedAt  int64  `json:"issuedAt"`
	ExpiresAt int64  `json:"expiresAt"`
	Host      string `json:"host"`
	Topic     string `json:"topic"`
}

var (
	jwtPattern   = regexp.MustCompile(`^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$`)
	topicPattern = regexp.MustCompile(`^[A-Za-z0-9.-]{3,128}$`)
	// A reader token is 32 random bytes in base64url, like a pairing token.
	pairingTokenPattern = regexp.MustCompile(`^[\w-]{43}$`)
)

func newAPNS(c config) (*apns, error) {
	if c.APNSTokenURL != "" {
		// No .p8 on this host: the provider token comes from Drel, so no
		// redirect is followed on the way there either.
		client := &http.Client{Timeout: 10 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
		return newAPNSTokenWithClient(c, client, ""), nil
	}
	if c.APNSKeyID == "" || c.APNSTeamID == "" || c.APNSKey == "" || c.APNSTopic == "" {
		return nil, errors.New("APNs is not configured")
	}
	data, err := os.ReadFile(c.APNSKey)
	if err != nil {
		return nil, err
	}
	block, _ := pem.Decode(data)
	if block == nil {
		return nil, errors.New("invalid APNs p8 file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok || key.Curve != elliptic.P256() {
		return nil, errors.New("APNs key must be P-256 ECDSA")
	}
	endpoint := "https://api.push.apple.com"
	if strings.EqualFold(c.APNSEnv, "sandbox") {
		endpoint = "https://api.sandbox.push.apple.com"
	}
	return newAPNSWithClient(c, key, &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: true}}, endpoint), nil
}
func newAPNSWithClient(c config, key *ecdsa.PrivateKey, client *http.Client, endpoint string) *apns {
	return &apns{cfg: c, key: key, client: client, topic: c.APNSTopic, endpoint: strings.TrimRight(endpoint, "/")}
}

// A test points the APNs requests at its own server with endpoint; empty
// means the grant's host is used.
func newAPNSTokenWithClient(c config, client *http.Client, endpoint string) *apns {
	return &apns{cfg: c, client: client, tokenURL: c.APNSTokenURL, topic: c.APNSTopic, endpoint: strings.TrimRight(endpoint, "/")}
}
func (a *apns) jwt() (string, error) {
	return a.bearer(false)
}

// bearer is the provider token for the next request: signed here from the
// .p8, or fetched from Drel when this host has no key.
func (a *apns) bearer(force bool) (string, error) {
	if a.tokenURL != "" {
		return a.grant(force)
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.token != "" && time.Since(a.issued) < 50*time.Minute {
		return a.token, nil
	}
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": a.cfg.APNSKeyID})
	payload, _ := json.Marshal(map[string]any{"iss": a.cfg.APNSTeamID, "iat": time.Now().Unix()})
	base := base64.RawURLEncoding.EncodeToString(header) + "." + base64.RawURLEncoding.EncodeToString(payload)
	hash := sha256.Sum256([]byte(base))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, hash[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	a.token = base + "." + base64.RawURLEncoding.EncodeToString(sig)
	a.issued = time.Now()
	return a.token, nil
}

// grant fetches the fleet-wide provider token from Drel. It is refreshed
// while ten minutes remain, and when the service is unreachable the current
// token carries on until a minute before it expires.
func (a *apns) grant(force bool) (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := time.Now()
	if !force && a.token != "" && a.expires.Sub(now) > 10*time.Minute {
		return a.token, nil
	}
	req, err := http.NewRequest(http.MethodGet, a.tokenURL, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("accept", "application/json")
	resp, err := a.client.Do(req)
	if err == nil {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
		resp.Body.Close()
		var g tokenGrant
		if resp.StatusCode == http.StatusOK && json.Unmarshal(body, &g) == nil &&
			g.Schema == "drel.apns-provider-token.v1" && jwtPattern.MatchString(g.Token) &&
			g.Host == "https://api.push.apple.com" && topicPattern.MatchString(g.Topic) &&
			g.ExpiresAt > now.Unix()+60 && g.ExpiresAt-g.IssuedAt <= 3600 {
			a.token, a.expires, a.topic = g.Token, time.Unix(g.ExpiresAt, 0), g.Topic
			if a.endpoint == "" {
				a.endpoint = g.Host
			}
			return a.token, nil
		}
	}
	if a.token != "" && a.expires.Sub(now) > time.Minute {
		return a.token, nil
	}
	return "", errors.New("APNs provider token unavailable")
}
func (a *apns) sendPayload(token string, payload map[string]any) error {
	encoded, _ := json.Marshal(payload)
	for attempt := 0; ; attempt++ {
		jwt, err := a.bearer(attempt > 0)
		if err != nil {
			return err
		}
		a.mu.Lock()
		endpoint, topic := a.endpoint, a.topic
		a.mu.Unlock()
		if endpoint == "" {
			return errors.New("APNs endpoint unknown")
		}
		req, err := http.NewRequest(http.MethodPost, endpoint+"/3/device/"+url.PathEscape(token), strings.NewReader(string(encoded)))
		if err != nil {
			return err
		}
		req.Header.Set("authorization", "bearer "+jwt)
		req.Header.Set("apns-topic", topic)
		req.Header.Set("apns-push-type", "alert")
		req.Header.Set("apns-priority", "10")
		req.Header.Set("content-type", "application/json")
		resp, err := a.client.Do(req)
		if err != nil {
			return err
		}
		if resp.StatusCode == http.StatusForbidden && a.tokenURL != "" && attempt == 0 {
			// Apple no longer honours that token: fetch a fresh one once and send again.
			io.Copy(io.Discard, io.LimitReader(resp.Body, 2048))
			resp.Body.Close()
			continue
		}
		defer resp.Body.Close()
		if resp.StatusCode/100 != 2 {
			b, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
			return fmt.Errorf("APNs %s: %s", resp.Status, strings.TrimSpace(string(b)))
		}
		return nil
	}
}

func (a *apns) sendEnvelope(token, opaque, messageID, sourceChannel string) error {
	payload := map[string]any{
		"aps":          map[string]any{"alert": map[string]string{"title": "", "body": ""}, "sound": "default", "mutable-content": 1},
		"drelEnvelope": opaque,
		"messageId":    messageID,
	}
	if sourceChannel != "" {
		payload["drelSourceChannel"] = sourceChannel
	}
	return a.sendPayload(token, payload)
}

func (a *apns) sendPlain(token string, input pushRequest, messageID, sourceChannel string) error {
	aps := map[string]any{"alert": map[string]string{"title": input.Title, "body": input.Body}, "mutable-content": 1}
	// Keep the official passive semantic: a passive notification must not carry
	// a sound key at all, otherwise iOS may still play the default sound.
	if input.Level != "passive" {
		if input.Sound != "" {
			aps["sound"] = input.Sound
		} else {
			aps["sound"] = "default"
		}
	}
	if input.Badge != nil {
		aps["badge"] = *input.Badge
	}
	if input.ThreadID != "" {
		aps["thread-id"] = input.ThreadID
	} else if input.Group != "" {
		aps["thread-id"] = input.Group
	}
	switch input.Level {
	case "passive", "active":
		aps["interruption-level"] = input.Level
	case "timeSensitive", "time-sensitive":
		aps["interruption-level"] = "time-sensitive"
	}
	if input.Copy != "" {
		aps["category"] = "DREL_COPY"
	}
	if input.IsDeleted != nil && *input.IsDeleted {
		aps["content-available"] = 1
	}

	payload := map[string]any{
		"aps":       aps,
		"messageId": messageID,
		// The top-level summary is retained just like the official service so
		// the NSE and the foreground path produce the same inbox message.
		"title": input.Title,
		"body":  input.Body,
	}
	add := func(key string, value any, present bool) {
		if present {
			payload[key] = value
		}
	}
	add("schema", input.Schema, input.Schema != "")
	add("type", input.Type, input.Type != "")
	add("subtitle", input.Subtitle, input.Subtitle != "")
	add("category", input.Category, input.Category != "")
	add("markdown", input.Markdown, input.Markdown != "")
	add("sound", input.Sound, input.Sound != "")
	if input.Badge != nil {
		add("badge", *input.Badge, true)
	}
	add("icon", input.Icon, input.Icon != "")
	add("image", input.Image, input.Image != "")
	add("group", input.Group, input.Group != "")
	add("threadId", input.ThreadID, input.ThreadID != "")
	add("url", input.URL, input.URL != "")
	add("copy", input.Copy, input.Copy != "")
	if input.IsArchive != nil {
		add("isArchive", *input.IsArchive, true)
	}
	add("level", input.Level, input.Level != "")
	if input.Volume != nil {
		add("volume", *input.Volume, true)
	}
	if input.IsCall != nil {
		add("call", *input.IsCall, true)
	}
	if input.AutoCopy != nil {
		add("autoCopy", *input.AutoCopy, true)
	}
	add("appId", input.AppID, input.AppID != "")
	add("route", input.Route, input.Route != "")
	add("mode", input.Mode, input.Mode != "")
	add("display", input.Display, input.Display != "")
	add("verificationCode", input.VerificationCode, input.VerificationCode != "")
	add("expiresAt", input.ExpiresAt, input.ExpiresAt != "")
	if input.TTL != nil {
		add("ttl", *input.TTL, true)
	}
	add("id", input.ReplacementID, input.ReplacementID != "")
	if input.IsDeleted != nil {
		add("delete", *input.IsDeleted, true)
	}
	add("actionState", input.ActionState, input.ActionState != "")
	if input.Schema == "webbridgekit.message.v1" {
		add("state", input.ActionState, input.ActionState != "")
	}
	add("requestId", input.RequestID, input.RequestID != "")
	add("contentType", input.ContentType, input.ContentType != "")
	add("qrPayload", input.QRPayload, input.QRPayload != "")
	add("statePath", input.StatePath, input.StatePath != "")
	if input.Revision != nil {
		add("revision", *input.Revision, true)
	}
	add("params", input.Params, len(input.Params) != 0)
	add("presentation", input.Presentation, input.Presentation != "")
	add("approval", input.Approval, len(input.Approval) != 0)
	// Stored content (ADR-0008): the text is on this host, sealed; the
	// notification carries where to fetch it.
	add("contentRef", input.storedRef, input.storedRef != nil)
	if sourceChannel != "" {
		payload["drelSourceChannel"] = sourceChannel
	}
	return a.sendPayload(token, payload)
}

type server struct {
	cfg     config
	store   *store
	apns    *apns
	gateway *gatewayStore
	content *contentStore
}

func (s *server) health(w http.ResponseWriter, _ *http.Request) {
	delivery := "none"
	if s.apns != nil && s.apns.tokenURL != "" {
		delivery = "token"
	} else if s.apns != nil {
		delivery = "key"
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"status":       "ok",
		"version":      serverVersion,
		"apnsReady":    s.apns != nil,
		"apnsDelivery": delivery,
	})
}
func (s *server) descriptor(w http.ResponseWriter, _ *http.Request) {
	descriptor := map[string]any{"schema": "drel.self-hosted-push.v1", "name": s.cfg.Name, "publicBaseURL": s.cfg.PublicURL, "registrationPath": "/self-hosted/register", "pairingPath": "/self-hosted/pairings", "pairingPagePath": "/self-hosted/pair", "recipientPath": "/self-hosted/recipients/{deviceKey}", "pushPath": "/push", "unregisterPath": "/unregister", "healthPath": "/health", "deliveryModes": []string{"direct", "encrypted"}}
	if s.content != nil {
		descriptor["contentPath"] = contentPathPrefix + "{id}"
		descriptor["contentMaxBytes"] = s.content.limits.MaxBytes
	}
	writeJSON(w, http.StatusOK, descriptor)
}

func (s *server) gatewayConfig(w http.ResponseWriter, r *http.Request) {
	if s.gateway.signer == nil {
		writeError(w, http.StatusServiceUnavailable, "Gateway signing key is not configured")
		return
	}
	pubKey := base64.RawURLEncoding.EncodeToString(s.gateway.signer.publicKey)
	writeJSON(w, http.StatusOK, map[string]any{
		"id":           s.gateway.signer.id,
		"name":         s.gateway.signer.name,
		"baseURL":      s.gateway.signer.baseURL,
		"healthPath":   "/health",
		"manifestPath": "/api/v1/html-apps",
		"publicKeyID":  s.gateway.signer.keyID,
		"publicKey":    pubKey,
	})
}

func (s *server) checkAdminAuth(r *http.Request) bool {
	if s.cfg.AdminAPIKey == "" {
		return true
	}
	auth := r.Header.Get("Authorization")
	if strings.HasPrefix(auth, "Bearer ") {
		return strings.TrimPrefix(auth, "Bearer ") == s.cfg.AdminAPIKey
	}
	return r.Header.Get("X-Admin-Key") == s.cfg.AdminAPIKey
}

func (s *server) htmlApps(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		list, err := s.gateway.list()
		if err != nil {
			writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"manifests": list})
	case http.MethodPost:
		if !s.checkAdminAuth(r) {
			writeError(w, http.StatusUnauthorized, "Invalid or missing API key")
			return
		}
		if s.gateway.signer == nil {
			writeError(w, http.StatusServiceUnavailable, "Gateway signing key is not configured")
			return
		}
		var payload map[string]any
		if err := decodeJSON(w, r, &payload); err != nil {
			writeError(w, http.StatusBadRequest, "Invalid JSON: "+err.Error())
			return
		}
		signed, err := s.gateway.save(payload)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, signed)
	default:
		w.Header().Set("allow", "GET, POST")
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *server) htmlAppDetail(w http.ResponseWriter, r *http.Request) {
	appID := strings.TrimPrefix(r.URL.Path, "/api/v1/html-apps/")
	appID = strings.Trim(appID, "/")
	if appID == "" {
		writeError(w, http.StatusBadRequest, "Missing appId")
		return
	}
	switch r.Method {
	case http.MethodGet:
		manifest, ok, err := s.gateway.get(appID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		if !ok {
			writeError(w, http.StatusNotFound, "HTML app manifest not found: "+appID)
			return
		}
		writeJSON(w, http.StatusOK, manifest)
	case http.MethodDelete:
		if !s.checkAdminAuth(r) {
			writeError(w, http.StatusUnauthorized, "Invalid or missing API key")
			return
		}
		if !s.gateway.remove(appID) {
			writeError(w, http.StatusNotFound, "HTML app manifest not found: "+appID)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	default:
		w.Header().Set("allow", "GET, DELETE")
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *server) sourceChannelFor(item registration) string {
	if item.SourceChannel != "" {
		return item.SourceChannel
	}
	// Existing registrations predate the persisted field. Derive the same
	// server-owned label at delivery time so an operator upgrade never requires
	// a customer to pair again.
	return "drel.selfhosted." + strings.ToLower(strings.TrimRight(s.cfg.PublicURL, "/"))
}
func (s *server) createPairing(w http.ResponseWriter, r *http.Request) {
	if s.apns == nil {
		writeError(w, http.StatusServiceUnavailable, "APNs is not configured")
		return
	}
	token, expiry, err := s.store.issue(clientIP(r))
	if err != nil {
		writeError(w, http.StatusTooManyRequests, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"schema": "drel.self-hosted-pairing.v1", "pairingToken": token, "expiresAt": expiry.UTC().Format(time.RFC3339), "configurationURL": "drel://self-hosted-push?server=" + url.QueryEscape(s.cfg.PublicURL) + "&token=" + token})
}
func (s *server) register(w http.ResponseWriter, r *http.Request) {
	if s.apns == nil {
		writeError(w, 503, "APNs is not configured")
		return
	}
	var input struct {
		DeviceToken         string `json:"deviceToken"`
		DeviceKey           string `json:"deviceKey"`
		EncryptionPublicKey string `json:"encryptionPublicKey"`
		PairingToken        string `json:"pairingToken"`
		Platform            string `json:"platform"`
		AppVersion          string `json:"appVersion"`
	}
	if decodeJSON(w, r, &input) != nil || input.DeviceToken == "" || input.DeviceKey == "" || !validKey(input.EncryptionPublicKey) || !s.store.consume(input.PairingToken) {
		writeError(w, 400, "invalid or expired pairing registration")
		return
	}
	// The device key travels in URL paths on the Bark-compatible surface, so
	// it must stay URL-safe. Control characters here would be
	// percent-encoded and then blocked by fronting WAFs.
	if !validDeviceKey(input.DeviceKey) {
		writeError(w, 400, "device key must be 6-128 URL-safe characters")
		return
	}
	// A fresh reader token with every registration: the one before belonged
	// to a pairing that is being replaced.
	readerRaw := make([]byte, 32)
	if _, err := rand.Read(readerRaw); err != nil {
		writeError(w, 500, "registration could not be persisted")
		return
	}
	reader := base64.RawURLEncoding.EncodeToString(readerRaw)
	if err := s.store.register(registration{
		DeviceToken: input.DeviceToken, DeviceKey: input.DeviceKey,
		EncryptionPublicKey: input.EncryptionPublicKey, Platform: input.Platform,
		AppVersion:    input.AppVersion,
		SourceChannel: "drel.selfhosted." + strings.ToLower(strings.TrimRight(s.cfg.PublicURL, "/")),
		Reader:        reader,
	}); err != nil {
		writeError(w, 500, "registration could not be persisted")
		return
	}
	writeJSON(w, 200, map[string]any{"schema": "drel.self-hosted-registration.v1", "deviceKey": input.DeviceKey, "pushURL": strings.TrimRight(s.cfg.PublicURL, "/") + "/" + input.DeviceKey, "reader": reader, "message": "Self-hosted direct and encrypted push are ready"})
}
func (s *server) recipient(w http.ResponseWriter, r *http.Request) {
	key := strings.TrimPrefix(r.URL.Path, "/self-hosted/recipients/")
	if key == "" || strings.Contains(key, "/") {
		writeError(w, 400, "invalid device key")
		return
	}
	item, ok := s.store.recipient(key)
	if !ok {
		writeError(w, 404, "no paired encrypted recipient")
		return
	}
	writeJSON(w, 200, map[string]any{"schema": "drel.self-hosted-recipient.v1", "deviceKey": key, "encryptionPublicKey": item.EncryptionPublicKey, "pushPath": "/push", "envelopeSchema": envelopeSchema})
}
func (s *server) push(w http.ResponseWriter, r *http.Request) {
	if s.apns == nil {
		writeError(w, 503, "APNs is not configured")
		return
	}
	var input pushRequest
	limit := int64(64 << 10)
	if s.content != nil {
		limit = s.content.bodyLimit()
	}
	if err := decodeJSONLimit(w, r, &input, limit); err != nil {
		var status *httpError
		if errors.As(err, &status) {
			writeError(w, status.status, status.message)
			return
		}
		writeError(w, http.StatusBadRequest, "invalid JSON push")
		return
	}
	input.normalize()
	if input.DeviceKey == "" {
		writeError(w, 400, "a deviceKey is required")
		return
	}
	recipient, ok := s.store.recipient(input.DeviceKey)
	if !ok {
		writeError(w, 404, "no paired recipient")
		return
	}
	if input.Envelope != "" {
		if input.hasOuterFields() {
			writeError(w, 400, "encrypted pushes cannot include outer message fields")
			return
		}
		env, ok := validEnvelope(input.Envelope)
		if !ok {
			writeError(w, 400, "invalid or expired drelEnvelope")
			return
		}
		if err := s.apns.sendEnvelope(recipient.DeviceToken, input.Envelope, env.MessageID, s.sourceChannelFor(recipient)); err != nil {
			log.Printf("APNs encrypted delivery failed for registered recipient: %v", err)
			writeError(w, 502, "APNs delivery failed")
			return
		}
		writeJSON(w, 200, map[string]any{"code": 200, "message": "encrypted push accepted", "messageId": env.MessageID})
		return
	}
	if !input.hasDirectContentOrAction() {
		writeError(w, 400, "a direct push needs a title, body, or supported action")
		return
	}
	// Stored content (ADR-0008): sealed here, kept here, referenced in the
	// notification. A reference must already belong to this device.
	var storedID string
	if input.hasContent() {
		if s.content == nil {
			writeError(w, http.StatusServiceUnavailable, "stored content is not configured")
			return
		}
		if input.Content != nil && input.ContentRef != nil {
			writeError(w, 400, "Send content or a stored content reference, not both")
			return
		}
		if recipient.Reader == "" {
			writeError(w, http.StatusConflict, "this pairing predates stored content; pair the phone again")
			return
		}
		if input.ContentRef != nil {
			id, ok := parseContentRef(input.ContentRef)
			if !ok {
				writeError(w, 400, "contentRef must be an id or a stored reference")
				return
			}
			ref, ok := s.content.reference(id, recipient.DeviceKey)
			if !ok {
				writeError(w, 404, "No such content for this device")
				return
			}
			input.storedRef = &ref
		} else {
			ref, err := s.storeContent(recipient, input.Content)
			if err != nil {
				writeError(w, err.status, err.message)
				return
			}
			input.storedRef, storedID = &ref, ref.ID
		}
	}
	messageID := input.messageID()
	if err := s.apns.sendPlain(recipient.DeviceToken, input, messageID, s.sourceChannelFor(recipient)); err != nil {
		// A notification Apple did not take leaves no content behind.
		if storedID != "" {
			s.content.remove(storedID)
		}
		log.Printf("APNs delivery failed for registered recipient: %v", err)
		writeError(w, 502, "APNs delivery failed")
		return
	}
	writeJSON(w, 200, map[string]any{"code": 200, "message": "direct push accepted", "messageId": messageID})
}

// barkPush keeps the short, copyable URL form for scripts. It is deliberately
// direct mode: content arrives at the server and is not claimed to be E2E.
func (s *server) barkPush(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Path
	// `POST /push` takes the key in its JSON body and `/<key>…` takes it in
	// the path. A sender that mixes the two — POST /push/<key> with the key in
	// the path — arrived here with `push` as the first segment, so a paired
	// key answered `no paired recipient`. Dropping the prefix leaves the rest
	// reading exactly like `/<key>…`. No device key can be `push`: keys are
	// six to 128 characters long.
	if strings.HasPrefix(path, "/push/") {
		path = path[len("/push"):]
	}
	parts := strings.Split(strings.Trim(strings.TrimPrefix(path, "/"), "/"), "/")
	if len(parts) == 0 || parts[0] == "" || len(parts) > 3 {
		writeError(w, 404, "not found")
		return
	}
	input := queryPushRequest(parts[0], r.URL.Query())
	// Bark sends content in a form-encoded or JSON body on POST /<key>.
	// Merge those fields before the discovery check, or a copied push URL
	// plus a body-only POST answers with the discovery document while the
	// sender believes the notification was delivered.
	bodyPresent, err := mergeBarkBodyFields(r, &input)
	if err != nil {
		writeError(w, 400, "invalid JSON push")
		return
	}
	// The Bark surface builds one notification; content that would be dropped
	// from it is refused rather than delivered without it.
	if input.hasContent() {
		writeError(w, 400, "long content goes through POST /push or POST /self-hosted/content")
		return
	}
	// The path carries the primary title/body; body and query parameters only
	// fill what the path leaves out. A bare key with no content anywhere is
	// the discovery surface (GET, or a body-less POST).
	if len(parts) == 1 && !bodyPresent && input.Title == "" && input.Body == "" && input.URL == "" {
		s.pushDiscovery(w, r, strings.TrimSuffix(parts[0], ".md"), strings.HasSuffix(parts[0], ".md"))
		return
	}
	if s.apns == nil {
		writeError(w, 503, "APNs is not configured")
		return
	}
	if len(parts) == 2 && input.Body == "" {
		input.Body = parts[1]
	}
	if len(parts) == 3 {
		if input.Title == "" {
			input.Title = parts[1]
		}
		if input.Body == "" {
			input.Body = parts[2]
		}
	}
	// The edge Worker gates the Bark surface on title/body only; badge-only
	// or delete-only payloads must go through POST /push, identically here.
	if input.Title == "" && input.Body == "" {
		writeError(w, 400, "a direct push needs a title, body, or supported action")
		return
	}
	recipient, ok := s.store.recipient(input.DeviceKey)
	if !ok {
		writeError(w, 404, "no paired recipient")
		return
	}
	messageID := input.messageID()
	if err := s.apns.sendPlain(recipient.DeviceToken, input, messageID, s.sourceChannelFor(recipient)); err != nil {
		log.Printf("APNs direct delivery failed for registered recipient: %v", err)
		writeError(w, 502, "APNs delivery failed")
		return
	}
	writeJSON(w, 200, map[string]any{"code": 200, "message": "direct push accepted", "messageId": messageID})
}

// servePairingPage mints a one-time pairing ticket and renders the QR code a
// phone can scan in Drel: Settings → 推送通道 → 添加或管理自定义通道 →
// 扫描配置码. Refreshing the page simply mints a fresh ticket; outstanding
// tickets expire on their own, so no logout or cleanup surface is needed.
func (s *server) servePairingPage(w http.ResponseWriter, r *http.Request) {
	if s.apns == nil {
		writeError(w, http.StatusServiceUnavailable, "APNs is not configured")
		return
	}
	token, expiry, err := s.store.issue(clientIP(r))
	if err != nil {
		writeError(w, http.StatusTooManyRequests, err.Error())
		return
	}
	configurationURL := "drel://self-hosted-push?server=" + url.QueryEscape(s.cfg.PublicURL) + "&token=" + token
	if r.URL.Query().Get("format") == "json" {
		writeJSON(w, 200, map[string]any{
			"schema":          "drel.self-hosted-pairing.v1",
			"pairingToken":    token,
			"expiresAt":       expiry.UTC().Format(time.RFC3339),
			"configurationURL": configurationURL,
		})
		return
	}
	escapedCode := html.EscapeString(configurationURL)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	page := `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>Drel Pairing</title><style>body{font:16px system-ui;background:#f5f7fb;color:#172033;margin:0}.wrap{max-width:560px;margin:auto;padding:48px 20px}.card{background:white;border-radius:24px;padding:28px;box-shadow:0 18px 60px #17203318}h1{margin-top:0}.muted{color:#697386}code{overflow-wrap:anywhere}.qr{width:264px;height:264px;margin:18px auto;background:white;border:1px solid #e3e7ef;border-radius:16px;display:flex;align-items:center;justify-content:center}.qr svg{width:88%;height:88%}button{border:0;border-radius:999px;padding:13px 20px;background:#5b5cf0;color:white;font-weight:700;width:100%}ol{padding-left:20px}a{color:#4d50d8}</style></head><body><main class="wrap"><section class="card"><p class="muted">Drel self-hosted push</p><h1>Pair this phone</h1><ol><li>Open <strong>Drel</strong> on the phone</li><li><strong>设置</strong> → <strong>推送通道</strong></li><li><strong>添加或管理自定义通道</strong></li><li><strong>扫描配置码</strong> — point it at the code below</li></ol><div id="qr" class="qr"><p class="muted">rendering…</p></div><p class="muted">The ticket expires <span id="exp"></span>. Refresh this page for a new one.</p><p><code>` + escapedCode + `</code></p><button id="copy">Copy configuration code</button><p id="result" class="muted"></p><hr><p><a href="https://drel.app/self-hosted/">Self-hosting guide</a> · <a href="?format=json">JSON</a></p></section></main><script>` + qrLibraryJS + `</script><script>const configURL=` + fmt.Sprintf("%q", configurationURL) + `;try{const q=qrcode(0,"M");q.addData(configURL);q.make();document.getElementById("qr").innerHTML=q.createSvgTag({cellSize:6,margin:2,scalable:true});}catch(e){document.getElementById("qr").innerHTML="<p class=muted>QR failed to render; use the code below.</p>"}document.getElementById("exp").textContent=new Date(` + fmt.Sprintf("%q", expiry.UTC().Format(time.RFC3339)) + `).toLocaleString();document.getElementById("copy").onclick=async()=>{try{await navigator.clipboard.writeText(configURL);result.textContent="Copied."}catch(e){result.textContent="Copy failed; select the code manually."}};</script></body></html>`
	_, _ = w.Write([]byte(page))
}

func (s *server) pushDiscovery(w http.ResponseWriter, r *http.Request, key string, markdownPath bool) {
	if _, ok := s.store.recipient(key); !ok {
		writeError(w, http.StatusNotFound, "no paired recipient")
		return
	}
	base := strings.TrimRight(s.cfg.PublicURL, "/")
	pushURL := base + "/" + key
	format := strings.ToLower(r.URL.Query().Get("format"))
	if format == "json" {
		w.Header().Set("x-robots-tag", "noindex, nofollow")
		writeJSON(w, 200, map[string]any{"schema": "drel.push-discovery.v1", "name": "Drel Push Discovery", "pushURL": pushURL, "api": map[string]string{"get": pushURL + "/{title}/{body}", "post": base + "/push", "postKey": pushURL, "mcp": base + "/mcp/" + key}, "documentation": "https://drel.app/self-hosted/", "source": "https://github.com/dyyz1993/Drel"})
		return
	}
	markdown := "# Drel Push Discovery\n\nThis address sends notifications to one Drel installation. Treat it as a secret capability.\n\n## Quick start\n\n```sh\ncurl '" + pushURL + "/Build%20ready/Open%20Drel'\n```\n\n## POST\n\nThe key is already in the address; the content goes in the body (form or JSON).\n\n```sh\ncurl -X POST '" + pushURL + "' \\\n  -d 'title=Build ready&body=Open Drel&group=CI'\n```\n\n## MCP (AI agents)\n\n```sh\nclaude mcp add drel --transport http '" + base + "/mcp/" + key + "'\n```\n\n## References\n\n- Product: https://drel.app/\n- Self-hosting: https://drel.app/self-hosted/\n- Source (GitHub access required): https://github.com/dyyz1993/Drel\n"
	if markdownPath || format == "markdown" || format == "md" || !strings.Contains(r.Header.Get("accept"), "text/html") {
		w.Header().Set("content-type", "text/markdown; charset=utf-8")
		w.Header().Set("cache-control", "no-store")
		w.Header().Set("x-robots-tag", "noindex, nofollow")
		_, _ = w.Write([]byte(markdown))
		return
	}
	escapedURL := html.EscapeString(pushURL)
	page := `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex,nofollow"><title>Drel Push Discovery</title><style>body{font:16px system-ui;background:#f5f7fb;color:#172033;margin:0}.wrap{max-width:760px;margin:auto;padding:48px 20px}.card{background:white;border-radius:24px;padding:28px;box-shadow:0 18px 60px #17203318}h1{margin-top:0}label{display:block;margin:16px 0 6px}input,textarea{box-sizing:border-box;width:100%;padding:13px;border:1px solid #ccd3df;border-radius:12px;font:inherit}button{margin-top:18px;border:0;border-radius:999px;padding:13px 20px;background:#5b5cf0;color:white;font-weight:700}.muted{color:#697386}code{overflow-wrap:anywhere}a{color:#4d50d8}</style></head><body><main class="wrap"><section class="card"><p class="muted">Drel developer endpoint</p><h1>Drel Push Discovery</h1><p>Send a notification to this Drel installation. Keep this address private; anyone holding it can send notifications.</p><p><code>` + escapedURL + `</code></p><p class="muted">AI agents: <code>claude mcp add drel --transport http ` + html.EscapeString(base+"/mcp/"+key) + `</code></p><form id="push"><label>Title</label><input id="title" value="Build ready"><label>Body</label><textarea id="body">Open Drel to inspect the result.</textarea><label>URL (optional)</label><input id="url" type="url" placeholder="https://example.com"><button>Send test notification</button></form><p id="result" class="muted"></p><hr><p><a href="https://drel.app/self-hosted/">Self-hosting guide</a> · <a href="https://github.com/dyyz1993/Drel">Source repository (access required)</a> · <a href="?format=markdown">Markdown</a></p></section></main><script>push.onsubmit=async(e)=>{e.preventDefault();const p='` + escapedURL + `/'+encodeURIComponent(title.value)+'/'+encodeURIComponent(body.value);const q=url.value?'?url='+encodeURIComponent(url.value):'';result.textContent='Sending…';try{const r=await fetch(p+q,{headers:{accept:'application/json'}});result.textContent=r.ok?'Sent successfully':('Failed: '+r.status)}catch{result.textContent='Network request failed'}}</script></body></html>`
	w.Header().Set("content-type", "text/html; charset=utf-8")
	w.Header().Set("cache-control", "no-store")
	w.Header().Set("x-robots-tag", "noindex, nofollow")
	_, _ = w.Write([]byte(page))
}

func (s *server) unregister(w http.ResponseWriter, r *http.Request) {
	var input struct {
		DeviceToken string `json:"deviceToken"`
		Key         string `json:"key"`
	}
	if decodeJSON(w, r, &input) != nil || input.DeviceToken == "" || input.Key == "" {
		writeError(w, 400, "deviceToken and key are required")
		return
	}
	removed, err := s.store.unregister(input.DeviceToken, input.Key)
	if err != nil {
		writeError(w, 500, "registration could not be removed")
		return
	}
	// A pairing that is gone takes its stored content with it.
	if removed && s.content != nil {
		s.content.removeDevice(input.Key)
	}
	writeJSON(w, 200, map[string]any{"removed": removed})
}

// storeContentHandler is POST /self-hosted/content: store for a sender who
// seals the notification themselves and puts the reference inside it.
func (s *server) storeContentHandler(w http.ResponseWriter, r *http.Request) {
	if s.apns == nil {
		writeError(w, 503, "APNs is not configured")
		return
	}
	var input struct {
		DeviceKey string          `json:"deviceKey"`
		Content   json.RawMessage `json:"content"`
	}
	limit := int64(64 << 10)
	if s.content != nil {
		limit = s.content.bodyLimit()
	}
	if err := decodeJSONLimit(w, r, &input, limit); err != nil {
		var status *httpError
		if errors.As(err, &status) {
			writeError(w, status.status, status.message)
			return
		}
		writeError(w, http.StatusBadRequest, "Expected deviceKey and content")
		return
	}
	if input.DeviceKey == "" {
		// Without a device key there is nothing to look up: the same 404 as /push.
		writeError(w, 404, "no paired recipient")
		return
	}
	recipient, ok := s.store.recipient(input.DeviceKey)
	if !ok {
		writeError(w, 404, "no paired recipient")
		return
	}
	ref, err := s.storeContent(recipient, presentJSON(input.Content))
	if err != nil {
		writeError(w, err.status, err.message)
		return
	}
	writeJSON(w, 200, map[string]any{"schema": contentSchema, "contentRef": ref})
}

// contentFetch is GET /api/v1/content/{id}?reader=: the phone opens a message
// and fetches what it references. The reader token is the pairing's, issued
// with its registration.
func (s *server) contentFetch(w http.ResponseWriter, r *http.Request) {
	if s.content == nil {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	reader := r.URL.Query().Get("reader")
	if len(reader) != 43 || !pairingTokenPattern.MatchString(reader) {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	recipient, ok := s.store.recipientByReader(reader)
	if !ok {
		writeError(w, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := strings.TrimPrefix(r.URL.Path, contentPathPrefix)
	if !contentIDPattern.MatchString(id) {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	envelope, found := s.content.fetch(id, recipient.DeviceKey, time.Now())
	if !found {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"schema": contentSchema, "id": id, "envelope": envelope})
}

func newMessageID() string {
	raw := make([]byte, 18)
	if _, err := rand.Read(raw); err != nil {
		return fmt.Sprintf("drel-%d", time.Now().UnixNano())
	}
	return base64.RawURLEncoding.EncodeToString(raw)
}

func validKey(value string) bool {
	raw, err := base64.RawURLEncoding.DecodeString(value)
	return err == nil && len(raw) == 32
}
func validDeviceKey(value string) bool {
	if len(value) < 6 || len(value) > 128 {
		return false
	}
	for _, r := range value {
		switch {
		case r >= 'A' && r <= 'Z', r >= 'a' && r <= 'z', r >= '0' && r <= '9', r == '_', r == '-':
		default:
			return false
		}
	}
	return true
}
func validEnvelope(value string) (envelope, bool) {
	raw, err := base64.RawURLEncoding.DecodeString(value)
	if err != nil {
		return envelope{}, false
	}
	var e envelope
	if json.Unmarshal(raw, &e) != nil || e.Schema != envelopeSchema || e.MessageID == "" || !validKey(e.EphemeralPublicKey) || e.Ciphertext == "" {
		return envelope{}, false
	}
	now := time.Now().Unix()
	return e, e.CreatedAt <= now+60 && e.ExpiresAt > now && e.ExpiresAt <= e.CreatedAt+600
}
func decodeJSON(w http.ResponseWriter, r *http.Request, v any) error {
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	defer r.Body.Close()
	d := json.NewDecoder(r.Body)
	d.DisallowUnknownFields()
	return d.Decode(v)
}
func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("content-type", "application/json")
	w.Header().Set("cache-control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}
func clientIP(r *http.Request) string {
	if ip := net.ParseIP(strings.TrimSpace(r.Header.Get("CF-Connecting-IP"))); ip != nil {
		return ip.String()
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err == nil {
		return host
	}
	return r.RemoteAddr
}
func loadConfig() config {
	return config{
		ListenAddr:        env("DREL_LISTEN_ADDR", "127.0.0.1:8080"),
		PublicURL:         strings.TrimRight(env("DREL_SELF_HOSTED_PUBLIC_BASE_URL", ""), "/"),
		Name:              env("DREL_SELF_HOSTED_NAME", "Drel Self-hosted Push"),
		DataDir:           env("DREL_DATA_DIR", "/var/lib/drel-selfhosted"),
		APNSKeyID:         os.Getenv("APNS_KEY_ID"),
		APNSTeamID:        os.Getenv("APNS_TEAM_ID"),
		APNSKey:           os.Getenv("APNS_KEY_PATH"),
		APNSTopic:         env("APNS_TOPIC", "com.webbridgekit.superapp"),
		APNSEnv:           env("APNS_ENVIRONMENT", "production"),
		APNSTokenURL:      strings.TrimRight(os.Getenv("DREL_APNS_TOKEN_URL"), "/"),
		GatewayID:         env("GATEWAY_ID", "drel-gateway"),
		GatewayName:       env("GATEWAY_NAME", "Drel Gateway"),
		GatewayPublicURL:  strings.TrimRight(env("GATEWAY_PUBLIC_BASE_URL", ""), "/"),
		GatewayKeyID:      os.Getenv("GATEWAY_KEY_ID"),
		GatewayPrivateKey: os.Getenv("GATEWAY_PRIVATE_KEY"),
		AdminAPIKey:       os.Getenv("ADMIN_API_KEY"),
		Content:           loadContentLimits(),
	}
}
func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}
func main() {
	c := loadConfig()
	if c.PublicURL == "" || (!strings.HasPrefix(c.PublicURL, "https://") && os.Getenv("DREL_ALLOW_HTTP") != "1") {
		log.Fatal("DREL_SELF_HOSTED_PUBLIC_BASE_URL must be an HTTPS URL (set DREL_ALLOW_HTTP=1 for dev)")
	}
	st, err := newStore(c.DataDir)
	if err != nil {
		log.Fatal(err)
	}
	gw, err := newGatewayStore(c.DataDir, c)
	if err != nil {
		log.Fatal(err)
	}
	a, err := newAPNS(c)
	if err != nil {
		log.Printf("APNs unavailable; pairings and pushes remain fail-closed: %v", err)
	}
	cs, err := newContentStore(c.DataDir, c.Content)
	if err != nil {
		log.Fatal(err)
	}
	s := &server{c, st, a, gw, cs}
	log.Printf("Drel unified Go server listening on %s", c.ListenAddr)
	log.Fatal(http.ListenAndServe(c.ListenAddr, s.handler()))
}

func (s *server) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/ping", func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("pong\n")) })
	mux.HandleFunc("/health", s.health)
	mux.HandleFunc("/.well-known/drel-push.json", s.descriptor)
	mux.HandleFunc("/self-hosted/pairings", method(http.MethodPost, s.createPairing))
	mux.HandleFunc("/self-hosted/pair", method(http.MethodGet, s.servePairingPage))
	mux.HandleFunc("/self-hosted/register", method(http.MethodPost, s.register))
	mux.HandleFunc("/self-hosted/recipients/", method(http.MethodGet, s.recipient))
	mux.HandleFunc("/push", method(http.MethodPost, s.push))
	mux.HandleFunc("/self-hosted/content", method(http.MethodPost, s.storeContentHandler))
	mux.HandleFunc("/unregister", method(http.MethodPost, s.unregister))
	mux.HandleFunc("/api/v1/gateway", method(http.MethodGet, s.gatewayConfig))
	mux.HandleFunc("/api/v1/html-apps", s.htmlApps)
	mux.HandleFunc("/api/v1/html-apps/", s.htmlAppDetail)
	mux.HandleFunc("/api/v1/content/", method(http.MethodGet, s.contentFetch))
	// The MCP surface owns /mcp; a bare "mcp" must never read as a device key.
	mux.HandleFunc("/mcp", s.serveMCP)
	mux.HandleFunc("/mcp/", s.serveMCP)
	mux.HandleFunc("/", methods([]string{http.MethodGet, http.MethodPost}, s.barkPush))
	return securityHeaders(mux)
}
func method(expected string, next http.HandlerFunc) http.HandlerFunc {
	return methods([]string{expected}, next)
}
func methods(expected []string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		for _, m := range expected {
			if r.Method == m {
				next(w, r)
				return
			}
		}
		w.Header().Set("allow", strings.Join(expected, ", "))
		writeError(w, 405, "method not allowed")
	}
}
func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("x-content-type-options", "nosniff")
		w.Header().Set("referrer-policy", "no-referrer")
		origin := r.Header.Get("Origin")
		if origin != "" {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Admin-Key")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS")
		}
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}
