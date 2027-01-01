package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"
)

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

func (s *store) saveLocked() error {
	data, err := json.Marshal(s.registrations)
	if err != nil {
		return err
	}
	return writeSnapshot(s.dataFile, data)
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
	return commitEntry(s.registrations, r.DeviceKey, &r, s.saveLocked)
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
	if err := commitEntry(s.registrations, key, nil, s.saveLocked); err != nil {
		return false, err
	}
	return true, nil
}

func digestToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return fmt.Sprintf("%x", sum[:])
}
