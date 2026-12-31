package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestValidEnvelopeAcceptsOnlyShortLivedStrictEnvelope(t *testing.T) {
	key := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	now := time.Now().Unix()
	encoded, err := json.Marshal(envelope{
		Schema: envelopeSchema, MessageID: "m1", CreatedAt: now - 1, ExpiresAt: now + 60,
		EphemeralPublicKey: key, Ciphertext: "opaque",
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := validEnvelope(base64.RawURLEncoding.EncodeToString(encoded)); !ok {
		t.Fatal("expected a valid strict envelope")
	}
	forged, _ := json.Marshal(envelope{
		Schema: envelopeSchema, MessageID: "m1", CreatedAt: now - 700, ExpiresAt: now + 1,
		EphemeralPublicKey: key, Ciphertext: "opaque",
	})
	if _, ok := validEnvelope(base64.RawURLEncoding.EncodeToString(forged)); ok {
		t.Fatal("accepted an envelope beyond the ten-minute maximum lifetime")
	}
}

func TestPairingsAreBoundedAndSingleUse(t *testing.T) {
	s, err := newStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	token, _, err := s.issue("127.0.0.1")
	if err != nil {
		t.Fatal(err)
	}
	if !s.consume(token) {
		t.Fatal("first pairing use must succeed")
	}
	if s.consume(token) {
		t.Fatal("pairing token replay must fail")
	}
	for i := 0; i < 5; i++ {
		if _, _, err := s.issue("127.0.0.1"); err != nil {
			t.Fatal(err)
		}
	}
	if _, _, err := s.issue("127.0.0.1"); err == nil {
		t.Fatal("expected per-IP pairing rate limit")
	}
}

type capturedAPNS struct {
	mu       sync.Mutex
	requests []map[string]any
}

func newEndToEndServer(t *testing.T) (*server, *capturedAPNS) {
	t.Helper()
	captured := &capturedAPNS{}
	apnsStub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("authorization") == "" || r.Header.Get("apns-topic") != "com.webbridgekit.superapp" {
			t.Errorf("missing APNs authorization or topic")
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		var payload map[string]any
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Errorf("decode APNs payload: %v", err)
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		captured.mu.Lock()
		captured.requests = append(captured.requests, payload)
		captured.mu.Unlock()
		w.WriteHeader(http.StatusOK)
	}))
	t.Cleanup(apnsStub.Close)
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	st, err := newStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	seed := make([]byte, 32)
	for i := range seed {
		seed[i] = byte(i + 1)
	}
	gwKey := base64.RawURLEncoding.EncodeToString(seed)
	c := config{
		PublicURL:         "https://push.example.test",
		APNSKeyID:         "KEY",
		APNSTeamID:        "TEAM",
		APNSTopic:         "com.webbridgekit.superapp",
		APNSEnv:           "production",
		GatewayID:         "gw-test",
		GatewayName:       "Test Gateway",
		GatewayKeyID:      "gw-key-1",
		GatewayPrivateKey: gwKey,
		AdminAPIKey:       "test-secret-key",
	}
	gw, err := newGatewayStore(t.TempDir(), c)
	if err != nil {
		t.Fatal(err)
	}
	cs, err := newContentStore(t.TempDir(), c.Content)
	if err != nil {
		t.Fatal(err)
	}
	return &server{cfg: c, store: st, apns: newAPNSWithClient(c, key, apnsStub.Client(), apnsStub.URL), gateway: gw, content: cs}, captured
}

func jsonRequest(t *testing.T, h http.Handler, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var reader *bytes.Reader
	if body == nil {
		reader = bytes.NewReader(nil)
	} else {
		encoded, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(encoded)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("content-type", "application/json")
	response := httptest.NewRecorder()
	h.ServeHTTP(response, req)
	return response
}

func pairAndRegister(t *testing.T, s *server) (http.Handler, string) {
	t.Helper()
	h := s.handler()
	pair := jsonRequest(t, h, http.MethodPost, "/self-hosted/pairings", nil)
	if pair.Code != http.StatusOK {
		t.Fatalf("pair returned %d: %s", pair.Code, pair.Body.String())
	}
	var pairing struct {
		Token string `json:"pairingToken"`
	}
	if err := json.NewDecoder(pair.Body).Decode(&pairing); err != nil {
		t.Fatal(err)
	}
	deviceKey := "device-key-for-test"
	publicKey := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	registered := jsonRequest(t, h, http.MethodPost, "/self-hosted/register", map[string]string{
		"pairingToken": pairing.Token, "deviceToken": "device-token-for-test", "deviceKey": deviceKey, "encryptionPublicKey": publicKey,
	})
	if registered.Code != http.StatusOK {
		t.Fatalf("register returned %d: %s", registered.Code, registered.Body.String())
	}
	return h, deviceKey
}

// Renaming a file over a directory fails even when the tests run as root.
// Keep the last successful snapshot so we can also compare a fresh store.
func failNextSnapshot(t *testing.T, path *string) {
	t.Helper()
	target := filepath.Join(filepath.Dir(*path), "not-a-file")
	if err := os.Mkdir(target, 0700); err != nil {
		t.Fatal(err)
	}
	*path = target
	t.Cleanup(func() {
		entries, err := os.ReadDir(filepath.Dir(target))
		if err != nil || len(entries) != 2 {
			t.Errorf("expected only the snapshot and blocking directory, got %v (%v)", entries, err)
		}
	})
}

func TestRegistrationPersistenceFailure(t *testing.T) {
	for _, operation := range []string{"create", "replace", "unregister"} {
		t.Run(operation, func(t *testing.T) {
			s, _ := newEndToEndServer(t)
			h, key := pairAndRegister(t, s)
			dir := filepath.Dir(s.store.dataFile)
			failNextSnapshot(t, &s.store.dataFile)
			var rec *httptest.ResponseRecorder
			if operation == "unregister" {
				rec = jsonRequest(t, h, http.MethodPost, "/unregister", map[string]string{
					"key": key, "deviceToken": "device-token-for-test",
				})
			} else {
				if operation == "create" {
					key = "another-device"
				}
				token, _, err := s.store.issue("127.0.0.1")
				if err != nil {
					t.Fatal(err)
				}
				rec = jsonRequest(t, h, http.MethodPost, "/self-hosted/register", map[string]string{
					"pairingToken": token, "deviceToken": "replacement", "deviceKey": key,
					"encryptionPublicKey": base64.RawURLEncoding.EncodeToString(make([]byte, 32)),
				})
			}
			if rec.Code != http.StatusInternalServerError {
				t.Errorf("expected 500, got %d", rec.Code)
			}
			reloaded, err := newStore(dir)
			if err != nil {
				t.Fatal(err)
			}
			if len(reloaded.registrations) != 1 || !reflect.DeepEqual(s.store.registrations, reloaded.registrations) {
				t.Error("failed registration change diverged from the committed snapshot")
			}
		})
	}
}

func TestGatewayPersistenceFailure(t *testing.T) {
	for _, operation := range []string{"create", "replace", "delete"} {
		t.Run(operation, func(t *testing.T) {
			s, gw, dir := newGatewayTestServer(t)
			manifest := map[string]any{"appId": "demo", "name": "Original", "startURL": "https://example.test/"}
			if _, err := gw.save(manifest); err != nil {
				t.Fatal(err)
			}
			failNextSnapshot(t, &gw.dataFile)
			method, path := http.MethodPost, "/api/v1/html-apps"
			if operation == "create" {
				manifest["appId"] = "another"
			} else if operation == "delete" {
				method, path = http.MethodDelete, path+"/demo"
			}
			manifest["name"] = "Replacement"
			body, err := json.Marshal(manifest)
			if err != nil {
				t.Fatal(err)
			}
			req := httptest.NewRequest(method, path, bytes.NewReader(body))
			req.Header.Set("Authorization", "Bearer "+s.cfg.AdminAPIKey)
			rec := httptest.NewRecorder()
			s.handler().ServeHTTP(rec, req)
			if rec.Code != http.StatusInternalServerError || strings.Contains(rec.Body.String(), dir) {
				t.Errorf("expected a generic 500, got %d: %s", rec.Code, rec.Body.String())
			}
			reloaded, err := newGatewayStore(dir, s.cfg)
			if err != nil {
				t.Fatal(err)
			}
			if len(reloaded.manifests) != 1 || !reflect.DeepEqual(gw.manifests, reloaded.manifests) {
				t.Error("failed manifest change diverged from the committed snapshot")
			}
		})
	}
}

func TestDirectEncryptedAndRevokedLifecycle(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	direct := jsonRequest(t, h, http.MethodPost, "/push", map[string]string{
		"deviceKey": deviceKey, "title": "Deployment complete", "body": "Build 61", "url": "https://drel.app/",
	})
	if direct.Code != http.StatusOK {
		t.Fatalf("direct push returned %d: %s", direct.Code, direct.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 1 {
		t.Fatalf("expected one APNs request, got %d", len(captured.requests))
	}
	plain := captured.requests[0]
	captured.mu.Unlock()
	if plain["url"] != "https://drel.app/" || plain["drelEnvelope"] != nil {
		t.Fatalf("direct payload was not passed as an ordinary APNs message: %#v", plain)
	}
	if plain["drelSourceChannel"] != "drel.selfhosted.https://push.example.test" {
		t.Fatalf("direct payload did not carry the relay-owned source label: %#v", plain)
	}

	now := time.Now().Unix()
	envelopeJSON, err := json.Marshal(envelope{Schema: envelopeSchema, MessageID: "encrypted-message", CreatedAt: now - 1, ExpiresAt: now + 60, EphemeralPublicKey: base64.RawURLEncoding.EncodeToString(make([]byte, 32)), Ciphertext: "opaque"})
	if err != nil {
		t.Fatal(err)
	}
	encrypted := jsonRequest(t, h, http.MethodPost, "/push", map[string]string{"deviceKey": deviceKey, "drelEnvelope": base64.RawURLEncoding.EncodeToString(envelopeJSON)})
	if encrypted.Code != http.StatusOK {
		t.Fatalf("encrypted push returned %d: %s", encrypted.Code, encrypted.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 2 {
		t.Fatalf("expected encrypted APNs request")
	}
	strict := captured.requests[1]
	captured.mu.Unlock()
	if strict["drelEnvelope"] == nil || strict["url"] != nil {
		t.Fatalf("strict payload exposed outer content: %#v", strict)
	}
	if strict["drelSourceChannel"] != "drel.selfhosted.https://push.example.test" {
		t.Fatalf("encrypted payload did not carry the relay-owned source label: %#v", strict)
	}

	revoked := jsonRequest(t, h, http.MethodPost, "/unregister", map[string]string{"deviceToken": "device-token-for-test", "key": deviceKey})
	if revoked.Code != http.StatusOK {
		t.Fatalf("unregister returned %d: %s", revoked.Code, revoked.Body.String())
	}
	afterRevoke := jsonRequest(t, h, http.MethodPost, "/push", map[string]string{"deviceKey": deviceKey, "title": "must not deliver"})
	if afterRevoke.Code != http.StatusNotFound {
		t.Fatalf("revoked key still delivered: %d", afterRevoke.Code)
	}
}

func TestBarkURLUsesTheDirectDeliveryPath(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	request := httptest.NewRequest(http.MethodGet, "/"+deviceKey+"/Build%20ready/Inspect%20the%20result?url=https%3A%2F%2Fdrel.app%2F", nil)
	response := httptest.NewRecorder()
	h.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("Bark URL returned %d: %s", response.Code, response.Body.String())
	}
	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != 1 || captured.requests[0]["drelEnvelope"] != nil {
		t.Fatalf("Bark URL did not use direct mode: %#v", captured.requests)
	}
}

func TestBarkPostBodyCarriesContent(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	// Bark documents a form-encoded body on POST /<key>: the copied push URL
	// already carries the key, so the body alone must be enough content.
	form := httptest.NewRequest(http.MethodPost, "/"+deviceKey, strings.NewReader("body=%E6%8E%A8%E9%80%81%E5%86%85%E5%AE%B9&group=example&ttl=600&badge=1&call=0"))
	form.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	formResponse := httptest.NewRecorder()
	h.ServeHTTP(formResponse, form)
	if formResponse.Code != http.StatusOK {
		t.Fatalf("form POST returned %d: %s", formResponse.Code, formResponse.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 1 {
		t.Fatalf("expected one APNs request after form POST, got %d", len(captured.requests))
	}
	formPayload := captured.requests[0]
	captured.mu.Unlock()
	if formPayload["body"] != "推送内容" || formPayload["group"] != "example" || formPayload["drelEnvelope"] != nil {
		t.Fatalf("form POST payload wrong: %#v", formPayload)
	}
	// Form values arrive as strings; the app decodes strict JSON types, so
	// they must reach APNs as the same types POST /push would carry.
	if formPayload["ttl"] != float64(600) || formPayload["badge"] != float64(1) || formPayload["call"] != false {
		t.Fatalf("form POST payload lost its field types: %#v", formPayload)
	}

	// Bark documents a JSON body on POST /<key> as well. "1" is accepted for
	// a boolean and a numeric string for a number, like the form posture.
	jsonPost := httptest.NewRequest(http.MethodPost, "/"+deviceKey, strings.NewReader(`{"title":"Test Title","body":"Test Body","badge":1,"call":"1","ttl":"600"}`))
	jsonPost.Header.Set("Content-Type", "application/json")
	jsonResponse := httptest.NewRecorder()
	h.ServeHTTP(jsonResponse, jsonPost)
	if jsonResponse.Code != http.StatusOK {
		t.Fatalf("JSON POST returned %d: %s", jsonResponse.Code, jsonResponse.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 2 {
		t.Fatalf("expected two APNs requests after JSON POST, got %d", len(captured.requests))
	}
	jsonPayload := captured.requests[1]
	captured.mu.Unlock()
	if jsonPayload["title"] != "Test Title" || jsonPayload["body"] != "Test Body" {
		t.Fatalf("JSON POST payload wrong: %#v", jsonPayload)
	}
	if jsonPayload["badge"] != float64(1) || jsonPayload["call"] != true || jsonPayload["ttl"] != float64(600) {
		t.Fatalf("JSON POST payload lost its field types: %#v", jsonPayload)
	}

	// A single path segment reads as the body (Bark semantics); JSON fields
	// fill the rest.
	mixed := httptest.NewRequest(http.MethodPost, "/"+deviceKey+"/Path%20seg%20body", strings.NewReader(`{"title":"JSON title"}`))
	mixed.Header.Set("Content-Type", "application/json")
	mixedResponse := httptest.NewRecorder()
	h.ServeHTTP(mixedResponse, mixed)
	if mixedResponse.Code != http.StatusOK {
		t.Fatalf("mixed POST returned %d: %s", mixedResponse.Code, mixedResponse.Body.String())
	}
	captured.mu.Lock()
	mixedPayload := captured.requests[2]
	count := len(captured.requests)
	captured.mu.Unlock()
	if mixedPayload["title"] != "JSON title" || mixedPayload["body"] != "Path seg body" {
		t.Fatalf("mixed POST payload wrong: %#v", mixedPayload)
	}

	// A body-less bare-key POST still serves discovery and pushes nothing.
	bare := httptest.NewRequest(http.MethodPost, "/"+deviceKey+"?format=json", nil)
	bareResponse := httptest.NewRecorder()
	h.ServeHTTP(bareResponse, bare)
	if bareResponse.Code != http.StatusOK || !strings.Contains(bareResponse.Body.String(), "drel.push-discovery.v1") {
		t.Fatalf("bare POST served %d: %s", bareResponse.Code, bareResponse.Body.String())
	}
	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != count {
		t.Fatalf("bare POST delivered a push: %#v", captured.requests)
	}

	// Malformed JSON is a client error, not a silent discovery page.
	bad := httptest.NewRequest(http.MethodPost, "/"+deviceKey, strings.NewReader("{not-json"))
	bad.Header.Set("Content-Type", "application/json")
	badResponse := httptest.NewRecorder()
	h.ServeHTTP(badResponse, bad)
	if badResponse.Code != http.StatusBadRequest {
		t.Fatalf("malformed JSON POST returned %d: %s", badResponse.Code, badResponse.Body.String())
	}

	// A JSON array is not a push object either.
	array := httptest.NewRequest(http.MethodPost, "/"+deviceKey, strings.NewReader(`[{"body":"nope"}]`))
	array.Header.Set("Content-Type", "application/json")
	arrayResponse := httptest.NewRecorder()
	h.ServeHTTP(arrayResponse, array)
	if arrayResponse.Code != http.StatusBadRequest {
		t.Fatalf("array JSON POST returned %d: %s", arrayResponse.Code, arrayResponse.Body.String())
	}
}

func TestPushKeyPathIsTheBarkSurface(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	// `POST /push` takes the key in its JSON body and `/<key>…` takes it in the
	// path. A sender that mixes the two used to reach barkPush with `push` as
	// the first segment, so a paired key answered `no paired recipient`.
	form := httptest.NewRequest(http.MethodPost, "/push/"+deviceKey, strings.NewReader("title=Build+ready&body=Open+Drel&group=CI"))
	form.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	formResponse := httptest.NewRecorder()
	h.ServeHTTP(formResponse, form)
	if formResponse.Code != http.StatusOK {
		t.Fatalf("POST /push/<key> returned %d: %s", formResponse.Code, formResponse.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 1 {
		captured.mu.Unlock()
		t.Fatalf("expected one APNs request after POST /push/<key>, got %d", len(captured.requests))
	}
	formPayload := captured.requests[0]
	captured.mu.Unlock()
	if formPayload["title"] != "Build ready" || formPayload["body"] != "Open Drel" || formPayload["drelEnvelope"] != nil {
		t.Fatalf("POST /push/<key> payload wrong: %#v", formPayload)
	}

	// A JSON body works the same way, and the key in the path wins over a
	// device_key field in the body.
	jsonPost := httptest.NewRequest(http.MethodPost, "/push/"+deviceKey, strings.NewReader(`{"device_key":"someone-else","title":"JSON title","body":"JSON body"}`))
	jsonPost.Header.Set("Content-Type", "application/json")
	jsonResponse := httptest.NewRecorder()
	h.ServeHTTP(jsonResponse, jsonPost)
	if jsonResponse.Code != http.StatusOK {
		t.Fatalf("POST /push/<key> with JSON returned %d: %s", jsonResponse.Code, jsonResponse.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 2 {
		captured.mu.Unlock()
		t.Fatalf("expected two APNs requests after the JSON POST, got %d", len(captured.requests))
	}
	jsonPayload := captured.requests[1]
	captured.mu.Unlock()
	if jsonPayload["title"] != "JSON title" || jsonPayload["body"] != "JSON body" {
		t.Fatalf("POST /push/<key> JSON payload wrong: %#v", jsonPayload)
	}

	// The Bark path forms keep working behind the prefix.
	path := httptest.NewRequest(http.MethodGet, "/push/"+deviceKey+"/Path%20title/Path%20body", nil)
	pathResponse := httptest.NewRecorder()
	h.ServeHTTP(pathResponse, path)
	if pathResponse.Code != http.StatusOK {
		t.Fatalf("GET /push/<key>/<title>/<body> returned %d: %s", pathResponse.Code, pathResponse.Body.String())
	}
	captured.mu.Lock()
	if len(captured.requests) != 3 {
		captured.mu.Unlock()
		t.Fatalf("expected three APNs requests after the path GET, got %d", len(captured.requests))
	}
	pathPayload := captured.requests[2]
	captured.mu.Unlock()
	if pathPayload["title"] != "Path title" || pathPayload["body"] != "Path body" {
		t.Fatalf("GET /push/<key>/<title>/<body> payload wrong: %#v", pathPayload)
	}

	// With nothing that carries content it is the discovery surface, like the
	// bare key, and an unknown key is still an unknown key: neither delivers.
	discovery := httptest.NewRequest(http.MethodPost, "/push/"+deviceKey+"?format=json", nil)
	discoveryResponse := httptest.NewRecorder()
	h.ServeHTTP(discoveryResponse, discovery)
	if discoveryResponse.Code != http.StatusOK || !strings.Contains(discoveryResponse.Body.String(), "drel.push-discovery.v1") {
		t.Fatalf("body-less POST /push/<key> served %d: %s", discoveryResponse.Code, discoveryResponse.Body.String())
	}
	unknown := httptest.NewRequest(http.MethodPost, "/push/unknownkey9", strings.NewReader("title=Build+ready"))
	unknown.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	unknownResponse := httptest.NewRecorder()
	h.ServeHTTP(unknownResponse, unknown)
	if unknownResponse.Code != http.StatusNotFound {
		t.Fatalf("POST /push/<unknown key> returned %d: %s", unknownResponse.Code, unknownResponse.Body.String())
	}
	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != 3 {
		t.Fatalf("discovery or an unknown key delivered a push: %#v", captured.requests)
	}
}

func TestPushDiscoveryNegotiatesHTMLMarkdownAndJSON(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)

	checks := []struct {
		path, accept, contentType, marker string
	}{
		{"/" + deviceKey, "text/html", "text/html", "Drel Push Discovery"},
		{"/" + deviceKey + ".md", "", "text/markdown", "# Drel Push Discovery"},
		{"/" + deviceKey + "?format=markdown", "text/html", "text/markdown", "## Quick start"},
		{"/" + deviceKey + "?format=json", "text/html", "application/json", `"schema":"drel.push-discovery.v1"`},
		// The discovery document advertises the POST body and MCP surfaces.
		{"/" + deviceKey + "?format=json", "text/html", "application/json", `"mcp":"https://push.example.test/mcp/` + deviceKey + `"`},
		{"/" + deviceKey + ".md", "", "text/markdown", "## MCP (AI agents)"},
	}
	for _, check := range checks {
		req := httptest.NewRequest(http.MethodGet, check.path, nil)
		req.Header.Set("accept", check.accept)
		response := httptest.NewRecorder()
		h.ServeHTTP(response, req)
		if response.Code != http.StatusOK || !strings.Contains(response.Header().Get("content-type"), check.contentType) || !strings.Contains(response.Body.String(), check.marker) {
			t.Fatalf("discovery %s failed: status=%d type=%q body=%s", check.path, response.Code, response.Header().Get("content-type"), response.Body.String())
		}
		if response.Header().Get("cache-control") != "no-store" || response.Header().Get("x-robots-tag") != "noindex, nofollow" || response.Header().Get("referrer-policy") != "no-referrer" {
			t.Fatalf("discovery security headers missing for %s", check.path)
		}
	}
}

func TestPushDiscoveryRequiresARegisteredKey(t *testing.T) {
	s, _ := newEndToEndServer(t)
	response := httptest.NewRecorder()
	s.handler().ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/unknown-key?format=json", nil))
	if response.Code != http.StatusNotFound {
		t.Fatalf("unknown discovery key returned %d", response.Code)
	}
}

func TestDirectPushPreservesOfficialRoutingAndPresentationFields(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	urlTarget := "https://pi-chat.example.test:8443/?token=demo-test-token"
	request := httptest.NewRequest(
		http.MethodGet,
		"/"+deviceKey+"/1112?mode=immersive&display=full&group=deploy&badge=3&level=time-sensitive&url="+url.QueryEscape(urlTarget),
		nil,
	)
	response := httptest.NewRecorder()
	h.ServeHTTP(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("Bark URL returned %d: %s", response.Code, response.Body.String())
	}

	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != 1 {
		t.Fatalf("expected one APNs request, got %#v", captured.requests)
	}
	payload := captured.requests[0]
	if payload["mode"] != "immersive" || payload["display"] != "full" || payload["url"] != urlTarget {
		t.Fatalf("direct route fields were dropped: %#v", payload)
	}
	if payload["group"] != "deploy" || payload["level"] != "time-sensitive" {
		t.Fatalf("direct presentation fields were dropped: %#v", payload)
	}
	aps, ok := payload["aps"].(map[string]any)
	if !ok || aps["badge"] != float64(3) || aps["interruption-level"] != "time-sensitive" {
		t.Fatalf("APNs alert fields do not match the official contract: %#v", payload)
	}
}

func TestJSONDirectPushPreservesTheExtendedOfficialContract(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	response := jsonRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey":    deviceKey,
		"schema":       "webbridgekit.message.v1",
		"type":         "markdown",
		"title":        "Release note",
		"body":         "**Drel** is ready",
		"markdown":     "**Drel** is ready",
		"threadId":     "deployments",
		"copy":         "release-token",
		"autoCopy":     true,
		"appId":        "drel.demo",
		"route":        "/release/62",
		"mode":         "immersive",
		"display":      "full",
		"presentation": "native",
		"params":       map[string]string{"source": "self-hosted"},
	})
	if response.Code != http.StatusOK {
		t.Fatalf("JSON push returned %d: %s", response.Code, response.Body.String())
	}
	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != 1 {
		t.Fatalf("expected one APNs request, got %#v", captured.requests)
	}
	payload := captured.requests[0]
	for key, want := range map[string]any{
		"schema": "webbridgekit.message.v1", "type": "markdown", "markdown": "**Drel** is ready",
		"threadId": "deployments", "copy": "release-token", "appId": "drel.demo", "route": "/release/62",
		"mode": "immersive", "display": "full", "presentation": "native", "state": "",
	} {
		if key == "state" {
			if _, exists := payload[key]; exists {
				t.Fatalf("state should be absent without an action state: %#v", payload)
			}
			continue
		}
		if payload[key] != want {
			t.Fatalf("JSON field %s was not forwarded: %#v", key, payload)
		}
	}
	if payload["autoCopy"] != true {
		t.Fatalf("JSON boolean field was not forwarded: %#v", payload)
	}
	params, ok := payload["params"].(map[string]any)
	if !ok || params["source"] != "self-hosted" {
		t.Fatalf("JSON params were not forwarded: %#v", payload)
	}
	aps, ok := payload["aps"].(map[string]any)
	if !ok || aps["thread-id"] != "deployments" || aps["category"] != "DREL_COPY" {
		t.Fatalf("JSON APNs fields do not match the official contract: %#v", payload)
	}
}

func TestJSONDirectPushCarriesEveryDocumentedPortableField(t *testing.T) {
	s, captured := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	response := jsonRequest(t, h, http.MethodPost, "/push", map[string]any{
		"deviceKey": deviceKey, "schema": "webbridgekit.message.v1", "type": "approval",
		"title": "Complete contract", "body": "Every portable field", "subtitle": "sub", "category": "deploy",
		"markdown": "**Every portable field**", "sound": "bell.caf", "badge": 7, "icon": "https://example.test/icon.png",
		"image": "https://example.test/image.png", "group": "release", "threadId": "thread-1", "url": "https://example.test/full",
		"copy": "copy-value", "isArchive": true, "level": "time-sensitive", "volume": 0.6, "call": true,
		"autoCopy": true, "appId": "drel.demo", "route": "/release", "mode": "immersive", "display": "full",
		"verificationCode": "482901", "expiresAt": "2026-09-08T16:00:00Z", "ttl": 90.5, "id": "replace-1",
		"delete": true, "actionState": "pending", "requestId": "request-1", "contentType": "approval",
		"qrPayload": "drel://qr", "statePath": "/state/1", "revision": 4, "params": map[string]string{"env": "test"},
		"presentation": "native", "approval": map[string]any{"actions": []map[string]any{{"id": "approve", "title": "Approve"}}},
	})
	if response.Code != http.StatusOK {
		t.Fatalf("complete JSON push returned %d: %s", response.Code, response.Body.String())
	}
	captured.mu.Lock()
	defer captured.mu.Unlock()
	if len(captured.requests) != 1 {
		t.Fatalf("expected one APNs request, got %#v", captured.requests)
	}
	payload := captured.requests[0]
	for key, want := range map[string]string{
		"schema": "webbridgekit.message.v1", "type": "approval", "title": "Complete contract", "body": "Every portable field",
		"subtitle": "sub", "category": "deploy", "markdown": "**Every portable field**", "sound": "bell.caf",
		"icon": "https://example.test/icon.png", "image": "https://example.test/image.png", "group": "release",
		"threadId": "thread-1", "url": "https://example.test/full", "copy": "copy-value", "level": "time-sensitive",
		"appId": "drel.demo", "route": "/release", "mode": "immersive", "display": "full", "verificationCode": "482901",
		"expiresAt": "2026-09-08T16:00:00Z", "id": "replace-1", "delete": "", "actionState": "pending",
		"state": "pending", "requestId": "request-1", "contentType": "approval", "qrPayload": "drel://qr",
		"statePath": "/state/1", "presentation": "native", "drelSourceChannel": "drel.selfhosted.https://push.example.test",
	} {
		if key == "delete" {
			if payload[key] != true {
				t.Fatalf("field %s was not forwarded: %#v", key, payload)
			}
			continue
		}
		if payload[key] != want {
			t.Fatalf("field %s was not forwarded: %#v", key, payload)
		}
	}
	for key, want := range map[string]any{"badge": float64(7), "isArchive": true, "volume": 0.6, "call": true, "autoCopy": true, "ttl": 90.5, "revision": float64(4)} {
		if payload[key] != want {
			t.Fatalf("typed field %s was not forwarded: %#v", key, payload)
		}
	}
	params, ok := payload["params"].(map[string]any)
	if !ok || params["env"] != "test" {
		t.Fatalf("params were not forwarded: %#v", payload)
	}
	approval, ok := payload["approval"].(map[string]any)
	if !ok || approval["actions"] == nil {
		t.Fatalf("approval payload was not forwarded: %#v", payload)
	}
	aps, ok := payload["aps"].(map[string]any)
	if !ok || aps["sound"] != "bell.caf" || aps["badge"] != float64(7) || aps["thread-id"] != "thread-1" || aps["interruption-level"] != "time-sensitive" || aps["category"] != "DREL_COPY" || aps["content-available"] != float64(1) {
		t.Fatalf("APNs metadata does not match the official contract: %#v", payload)
	}
}

func TestEncryptedPushRejectsAnyPlaintextPresentationWrapper(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	now := time.Now().Unix()
	encoded, err := json.Marshal(envelope{
		Schema: envelopeSchema, MessageID: "encrypted-message", CreatedAt: now - 1, ExpiresAt: now + 60,
		EphemeralPublicKey: base64.RawURLEncoding.EncodeToString(make([]byte, 32)), Ciphertext: "opaque",
	})
	if err != nil {
		t.Fatal(err)
	}
	response := jsonRequest(t, h, http.MethodPost, "/push", map[string]string{
		"deviceKey": deviceKey, "drelEnvelope": base64.RawURLEncoding.EncodeToString(encoded), "mode": "immersive",
	})
	if response.Code != http.StatusBadRequest {
		t.Fatalf("encrypted push accepted a plaintext presentation wrapper: %d %s", response.Code, response.Body.String())
	}
}

func TestDirectPushRejectsSenderSuppliedSourceChannel(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h, deviceKey := pairAndRegister(t, s)
	response := jsonRequest(t, h, http.MethodPost, "/push", map[string]string{
		"deviceKey": deviceKey, "title": "spoof", "drelSourceChannel": "official",
	})
	if response.Code != http.StatusBadRequest {
		t.Fatalf("sender-controlled source label should be rejected, got %d %s", response.Code, response.Body.String())
	}
}

// newGatewayTestServer returns a server that has a signing key but no APNs
// credential, which is the configuration an option-B gateway deployment uses.
// The returned dataDir is the directory the gateway store persists into.
func newGatewayTestServer(t *testing.T) (*server, *gatewayStore, string) {
	t.Helper()
	seed := make([]byte, 32)
	for i := range seed {
		seed[i] = byte(i + 7)
	}
	dataDir := t.TempDir()
	c := config{
		PublicURL:         "https://hub.example.test",
		GatewayID:         "gw-go-test",
		GatewayName:       "Go Gateway Test",
		GatewayPublicURL:  "https://hub.example.test",
		GatewayKeyID:      "gw-key-go",
		GatewayPrivateKey: base64.RawURLEncoding.EncodeToString(seed),
		AdminAPIKey:       "test-admin-key",
	}
	gw, err := newGatewayStore(dataDir, c)
	if err != nil {
		t.Fatal(err)
	}
	return &server{cfg: c, gateway: gw}, gw, dataDir
}

func TestGatewayConfigReturnsPublicKeyAndContract(t *testing.T) {
	s, _, _ := newGatewayTestServer(t)
	h := s.handler()

	response := jsonRequest(t, h, http.MethodGet, "/api/v1/gateway", nil)
	if response.Code != http.StatusOK {
		t.Fatalf("gateway config returned %d: %s", response.Code, response.Body.String())
	}
	var cfg map[string]any
	if err := json.NewDecoder(response.Body).Decode(&cfg); err != nil {
		t.Fatal(err)
	}
	if cfg["id"] != "gw-go-test" || cfg["name"] != "Go Gateway Test" {
		t.Fatalf("gateway identity mismatch: %#v", cfg)
	}
	if cfg["healthPath"] != "/health" || cfg["manifestPath"] != "/api/v1/html-apps" {
		t.Fatalf("gateway path contract mismatch: %#v", cfg)
	}
	if cfg["publicKeyID"] != "gw-key-go" {
		t.Fatalf("publicKeyID mismatch: %#v", cfg)
	}
	pubValue, _ := cfg["publicKey"].(string)
	if pubValue == "" {
		t.Fatal("publicKey must be present")
	}
	raw, err := base64.RawURLEncoding.DecodeString(pubValue)
	if err != nil || len(raw) != ed25519.PublicKeySize {
		t.Fatalf("publicKey must decode to %d bytes: %v", ed25519.PublicKeySize, err)
	}
}

func TestGatewayConfigFailsClosedWithoutSigningKey(t *testing.T) {
	c := config{PublicURL: "https://hub.example.test"}
	gw, err := newGatewayStore(t.TempDir(), c)
	if err != nil {
		t.Fatal(err)
	}
	s := &server{cfg: c, gateway: gw}
	response := jsonRequest(t, s.handler(), http.MethodGet, "/api/v1/gateway", nil)
	if response.Code != http.StatusServiceUnavailable {
		t.Fatalf("gateway without a signing key must fail closed with 503, got %d", response.Code)
	}
}

func TestGatewayManifestSaveSignsAndVerifies(t *testing.T) {
	s, gw, dataDir := newGatewayTestServer(t)
	h := s.handler()

	manifest := map[string]any{
		"schemaVersion":  "1",
		"appId":          "com.example.orders",
		"name":           "Order Assistant",
		"startURL":       "https://app.example.com/app/index.html",
		"allowedOrigins": []string{"https://app.example.com"},
		"capabilities":   []string{},
		"routes":         []string{"/app/index.html"},
		"cache": map[string]any{
			"strategy": "networkOnly", "version": "1", "persistent": false,
		},
	}
	req := httptest.NewRequest(http.MethodPost, "/api/v1/html-apps", func() io.Reader {
		encoded, _ := json.Marshal(manifest)
		return bytes.NewReader(encoded)
	}())
	req.Header.Set("content-type", "application/json")
	req.Header.Set("Authorization", "Bearer test-admin-key")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("save manifest returned %d: %s", rec.Code, rec.Body.String())
	}

	var saved map[string]any
	if err := json.NewDecoder(rec.Body).Decode(&saved); err != nil {
		t.Fatal(err)
	}
	sig, ok := saved["signature"].(map[string]any)
	if !ok {
		t.Fatalf("saved manifest carries no signature: %#v", saved)
	}
	if sig["algorithm"] != "ed25519" || sig["keyId"] != "gw-key-go" {
		t.Fatalf("signature metadata mismatch: %#v", sig)
	}
	sigBytes, err := base64.RawURLEncoding.DecodeString(sig["value"].(string))
	if err != nil {
		t.Fatalf("signature value is not Base64URL: %v", err)
	}

	// Verify the signature the way the phone does: rebuild the unsigned
	// payload with sorted keys and check it against the public key.
	unsigned := make(map[string]any, len(saved))
	for k, v := range saved {
		if k != "signature" {
			unsigned[k] = v
		}
	}
	canonical, err := json.Marshal(unsigned)
	if err != nil {
		t.Fatal(err)
	}
	if !ed25519.Verify(gw.signer.publicKey, canonical, sigBytes) {
		t.Fatal("the saved signature does not verify against the gateway public key")
	}

	// The list and the single fetch must return the same signed document.
	listResponse := jsonRequest(t, h, http.MethodGet, "/api/v1/html-apps", nil)
	if listResponse.Code != http.StatusOK {
		t.Fatalf("list returned %d", listResponse.Code)
	}
	var list struct {
		Manifests []map[string]any `json:"manifests"`
	}
	if err := json.NewDecoder(listResponse.Body).Decode(&list); err != nil {
		t.Fatal(err)
	}
	if len(list.Manifests) != 1 || list.Manifests[0]["appId"] != "com.example.orders" {
		t.Fatalf("list does not contain the saved app: %#v", list.Manifests)
	}
	detail := jsonRequest(t, h, http.MethodGet, "/api/v1/html-apps/com.example.orders", nil)
	if detail.Code != http.StatusOK {
		t.Fatalf("detail returned %d", detail.Code)
	}

	// The persisted file must round-trip into a fresh store over the same
	// data directory.
	reloaded, err := newGatewayStore(dataDir, s.cfg)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := reloaded.manifests["com.example.orders"]; !ok {
		t.Fatal("the manifest was not persisted to html-apps.json")
	}
}

func TestGatewaySaveRequiresTheAdminKey(t *testing.T) {
	s, _, _ := newGatewayTestServer(t)
	h := s.handler()

	manifest := map[string]any{
		"schemaVersion": "1", "appId": "com.example.auth", "name": "Auth",
		"startURL": "https://app.example.com/", "allowedOrigins": []string{"https://app.example.com"},
		"capabilities": []string{}, "routes": []string{"/"},
		"cache": map[string]any{"strategy": "networkOnly", "version": "1", "persistent": false},
	}

	// No Authorization header.
	req := httptest.NewRequest(http.MethodPost, "/api/v1/html-apps", func() io.Reader {
		encoded, _ := json.Marshal(manifest)
		return bytes.NewReader(encoded)
	}())
	req.Header.Set("content-type", "application/json")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("save without the admin key must be 401, got %d", rec.Code)
	}

	// Wrong key.
	req = httptest.NewRequest(http.MethodPost, "/api/v1/html-apps", func() io.Reader {
		encoded, _ := json.Marshal(manifest)
		return bytes.NewReader(encoded)
	}())
	req.Header.Set("content-type", "application/json")
	req.Header.Set("Authorization", "Bearer wrong-key")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("save with the wrong admin key must be 401, got %d", rec.Code)
	}

	// Delete also requires the key.
	del := httptest.NewRequest(http.MethodDelete, "/api/v1/html-apps/com.example.auth", nil)
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, del)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("delete without the admin key must be 401, got %d", rec.Code)
	}
}

func TestGatewayRejectsIncompleteManifests(t *testing.T) {
	s, _, _ := newGatewayTestServer(t)
	h := s.handler()

	for name, body := range map[string]map[string]any{
		"missing-appId":    {"schemaVersion": "1", "name": "X", "startURL": "https://x.example.com/"},
		"missing-name":     {"schemaVersion": "1", "appId": "x.y", "startURL": "https://x.example.com/"},
		"missing-startURL": {"schemaVersion": "1", "appId": "x.y", "name": "X"},
	} {
		req := httptest.NewRequest(http.MethodPost, "/api/v1/html-apps", func() io.Reader {
			encoded, _ := json.Marshal(body)
			return bytes.NewReader(encoded)
		}())
		req.Header.Set("content-type", "application/json")
		req.Header.Set("Authorization", "Bearer test-admin-key")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("%s must be rejected with 400, got %d: %s", name, rec.Code, rec.Body.String())
		}
	}
}

func TestGatewayDeleteRemovesTheManifest(t *testing.T) {
	s, _, _ := newGatewayTestServer(t)
	h := s.handler()

	manifest := map[string]any{
		"schemaVersion": "1", "appId": "com.example.gone", "name": "Gone",
		"startURL": "https://app.example.com/", "allowedOrigins": []string{"https://app.example.com"},
		"capabilities": []string{}, "routes": []string{"/"},
		"cache": map[string]any{"strategy": "networkOnly", "version": "1", "persistent": false},
	}
	req := httptest.NewRequest(http.MethodPost, "/api/v1/html-apps", func() io.Reader {
		encoded, _ := json.Marshal(manifest)
		return bytes.NewReader(encoded)
	}())
	req.Header.Set("content-type", "application/json")
	req.Header.Set("Authorization", "Bearer test-admin-key")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("save returned %d: %s", rec.Code, rec.Body.String())
	}

	del := httptest.NewRequest(http.MethodDelete, "/api/v1/html-apps/com.example.gone", nil)
	del.Header.Set("Authorization", "Bearer test-admin-key")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, del)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("delete returned %d", rec.Code)
	}

	detail := jsonRequest(t, h, http.MethodGet, "/api/v1/html-apps/com.example.gone", nil)
	if detail.Code != http.StatusNotFound {
		t.Fatalf("deleted manifest must 404, got %d", detail.Code)
	}
}

func TestHealthReportsVersionAndReadiness(t *testing.T) {
	s, _, _ := newGatewayTestServer(t)
	response := jsonRequest(t, s.handler(), http.MethodGet, "/health", nil)
	if response.Code != http.StatusOK {
		t.Fatalf("health returned %d", response.Code)
	}
	var health map[string]any
	if err := json.NewDecoder(response.Body).Decode(&health); err != nil {
		t.Fatal(err)
	}
	if health["status"] != "ok" {
		t.Fatalf("health status mismatch: %#v", health)
	}
	if _, ok := health["version"].(string); !ok || health["version"] == "" {
		t.Fatalf("health must expose the server version: %#v", health)
	}
	if _, ok := health["apnsReady"].(bool); !ok {
		t.Fatalf("health must expose apnsReady: %#v", health)
	}
}

func TestPairingPageServesQRAndWorksWithRegister(t *testing.T) {
	s, _ := newEndToEndServer(t)
	h := s.handler()

	response := jsonRequest(t, h, http.MethodGet, "/self-hosted/pair", nil)
	if response.Code != http.StatusOK {
		t.Fatalf("pair page returned %d", response.Code)
	}
	page := response.Body.String()
	if !strings.Contains(page, "<svg") && !strings.Contains(page, "qrcode") {
		t.Fatal("pair page must embed the QR renderer")
	}
	if !strings.Contains(page, "drel://self-hosted-push?server=") {
		t.Fatal("pair page must carry the configuration URL")
	}

	jsonResponse := jsonRequest(t, h, http.MethodGet, "/self-hosted/pair?format=json", nil)
	if jsonResponse.Code != http.StatusOK {
		t.Fatalf("pair json returned %d", jsonResponse.Code)
	}
	var payload struct {
		Schema           string `json:"schema"`
		PairingToken     string `json:"pairingToken"`
		ConfigurationURL string `json:"configurationURL"`
	}
	if err := json.NewDecoder(jsonResponse.Body).Decode(&payload); err != nil {
		t.Fatal(err)
	}
	if payload.Schema != "drel.self-hosted-pairing.v1" || payload.PairingToken == "" {
		t.Fatalf("pairing payload mismatch: %#v", payload)
	}
	if !strings.Contains(payload.ConfigurationURL, "token="+payload.PairingToken) {
		t.Fatalf("configuration URL must carry the token: %s", payload.ConfigurationURL)
	}

	// The minted ticket must complete a real registration.
	encodedKey := base64.RawURLEncoding.EncodeToString(bytes.Repeat([]byte{7}, 32))
	regBody := map[string]any{
		"deviceToken":         "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
		"deviceKey":           "pairpage1",
		"encryptionPublicKey": encodedKey,
		"pairingToken":        payload.PairingToken,
		"platform":            "iOS",
	}
	reg := jsonRequest(t, h, http.MethodPost, "/self-hosted/register", regBody)
	if reg.Code != http.StatusOK {
		t.Fatalf("register with the page ticket returned %d: %s", reg.Code, reg.Body.String())
	}
}

// A host with no .p8 fetches the provider token from Drel and talks to Apple
// itself (ADR-0007): one fetch an hour, one retry when Apple stops honouring
// the token, and the cached token carries on while Drel is unreachable.
func TestAPNsTokenFromDrelInsteadOfASignedKey(t *testing.T) {
	var mu sync.Mutex
	var apple []string // "bearer <token> <topic>" per request
	forbidden := 0
	appleStub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		apple = append(apple, r.Header.Get("authorization")+" "+r.Header.Get("apns-topic"))
		status := http.StatusOK
		if forbidden > 0 {
			status, forbidden = http.StatusForbidden, forbidden-1
		}
		mu.Unlock()
		w.WriteHeader(status)
	}))
	t.Cleanup(appleStub.Close)
	now := time.Now().Unix()
	grant := tokenGrant{Schema: "drel.apns-provider-token.v1", Token: "h.c.one", IssuedAt: now, ExpiresAt: now + 3600,
		Host: "https://api.push.apple.com", Topic: "com.webbridgekit.superapp"}
	fetches, tokenStatus := 0, http.StatusOK
	tokenStub := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet || r.URL.Path != "/managed-push/apns-token" {
			t.Errorf("unexpected token request %s %s", r.Method, r.URL.Path)
		}
		mu.Lock()
		fetches++
		status, served := tokenStatus, grant
		mu.Unlock()
		writeJSON(w, status, served)
	}))
	t.Cleanup(tokenStub.Close)
	seen := func() (int, []string) {
		mu.Lock()
		defer mu.Unlock()
		return fetches, append([]string(nil), apple...)
	}
	c := config{PublicURL: "https://push.example.test", APNSTopic: "ignored.when.fetched",
		APNSTokenURL: tokenStub.URL + "/managed-push/apns-token"}
	a := newAPNSTokenWithClient(c, tokenStub.Client(), appleStub.URL)
	payload := map[string]any{"drelEnvelope": "opaque"}
	for i := 0; i < 2; i++ {
		if err := a.sendPayload("ab", payload); err != nil {
			t.Fatal(err)
		}
	}
	// Two messages, one fetch, the topic from the grant.
	count, sent := seen()
	if count != 1 || len(sent) != 2 {
		t.Fatalf("fetches=%d apple=%q", count, sent)
	}
	for _, got := range sent {
		if got != "bearer h.c.one com.webbridgekit.superapp" {
			t.Fatalf("Apple saw %q", got)
		}
	}
	if a.endpoint != appleStub.URL {
		t.Fatalf("endpoint %q", a.endpoint)
	}
	// Apple stops honouring the token: one more fetch, then the new token.
	mu.Lock()
	grant.Token, forbidden = "h.c.two", 1
	mu.Unlock()
	if err := a.sendPayload("ab", payload); err != nil {
		t.Fatal(err)
	}
	count, sent = seen()
	if count != 2 || sent[2] != "bearer h.c.one com.webbridgekit.superapp" || sent[3] != "bearer h.c.two com.webbridgekit.superapp" {
		t.Fatalf("after 403: fetches=%d apple=%q", count, sent)
	}
	// Drel is down: the cached token carries on until a minute before it expires.
	mu.Lock()
	tokenStatus = http.StatusServiceUnavailable
	mu.Unlock()
	if got, err := a.grant(true); err != nil || got != "h.c.two" {
		t.Fatalf("cached grant: %q %v", got, err)
	}
	a.mu.Lock()
	a.expires = time.Now().Add(30 * time.Second)
	a.mu.Unlock()
	if _, err := a.grant(true); err == nil {
		t.Fatal("an expired grant must not be handed out")
	}
	// A grant for another host, or not a JWT, is refused outright.
	mu.Lock()
	tokenStatus, grant.Host = http.StatusOK, "https://evil.example"
	mu.Unlock()
	if _, err := a.grant(true); err == nil {
		t.Fatal("a grant for another host must be refused")
	}
	mu.Lock()
	grant.Host, grant.Token = "https://api.push.apple.com", "not-a-jwt"
	mu.Unlock()
	if _, err := a.grant(true); err == nil {
		t.Fatal("a grant that is not a JWT must be refused")
	}
}

func TestTokenModeNeedsNoKeyAndSignsNothing(t *testing.T) {
	c := config{APNSTokenURL: "https://api.drel.app/managed-push/apns-token"}
	a, err := newAPNS(c)
	if err != nil || a == nil || a.key != nil || a.tokenURL != c.APNSTokenURL {
		t.Fatalf("token mode must not require a .p8: %v", err)
	}
	if _, err := newAPNS(config{APNSKeyID: "KEY", APNSTeamID: "TEAM", APNSTopic: "com.webbridgekit.superapp"}); err == nil {
		t.Fatal("key mode still requires the key file")
	}
	// /health names the mode, so an operator can tell which relay is running.
	s := &server{cfg: c, apns: a}
	response := jsonRequest(t, s.handler(), http.MethodGet, "/health", nil)
	var health map[string]any
	if err := json.NewDecoder(response.Body).Decode(&health); err != nil {
		t.Fatal(err)
	}
	if health["apnsDelivery"] != "token" || health["apnsReady"] != true {
		t.Fatalf("token mode health: %#v", health)
	}
}
