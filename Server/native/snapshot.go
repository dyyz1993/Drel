package main

import (
	"os"
	"path/filepath"
)

// The caller holds the store lock until persistence succeeds or the previous
// value is restored. A nil replacement deletes the entry.
func commitEntry[T any](entries map[string]T, key string, replacement *T, persist func() error) error {
	previous, existed := entries[key]
	if replacement == nil {
		delete(entries, key)
	} else {
		entries[key] = *replacement
	}
	if err := persist(); err != nil {
		if existed {
			entries[key] = previous
		} else {
			delete(entries, key)
		}
		return err
	}
	return nil
}

// Write beside the destination so rename publishes a complete snapshot.
func writeSnapshot(path string, data []byte) error {
	tmp, err := os.CreateTemp(filepath.Dir(path), filepath.Base(path)+".tmp-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err = tmp.Write(data); err == nil {
		err = tmp.Sync()
	}
	closeErr := tmp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(tmp.Name(), path)
}
