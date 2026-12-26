package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sort"
	"sync"
)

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

var errManifestPersistence = errors.New("manifest could not be persisted")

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

	// Persist the unsigned document (consistent with Swift storage)
	unsigned := make(map[string]any, len(signed))
	for k, v := range signed {
		if k != "signature" {
			unsigned[k] = v
		}
	}
	if err := commitEntry(gs.manifests, appID, &unsigned, gs.persistLocked); err != nil {
		return nil, fmt.Errorf("%w: %w", errManifestPersistence, err)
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
	return writeSnapshot(gs.dataFile, data)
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

func (gs *gatewayStore) remove(appID string) (bool, error) {
	gs.mu.Lock()
	defer gs.mu.Unlock()

	if _, ok := gs.manifests[appID]; !ok {
		return false, nil
	}
	if err := commitEntry(gs.manifests, appID, nil, gs.persistLocked); err != nil {
		return false, err
	}
	return true, nil
}
