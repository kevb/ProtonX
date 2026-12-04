// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type memBackend struct {
	data []byte
}

func (m *memBackend) Read() ([]byte, error) {
	if len(m.data) == 0 {
		return nil, errNoSession
	}
	return append([]byte(nil), m.data...), nil
}
func (m *memBackend) Write(b []byte) error {
	m.data = append([]byte(nil), b...)
	return nil
}
func (m *memBackend) Delete() error {
	m.data = nil
	return nil
}

func TestDecodePacketRejectsMalformedInputs(t *testing.T) {
	cases := []string{
		`{"schema":2,"id":1,"command":{"method":"restore"}}`,
		`{"schema":1,"id":0,"command":{"method":"restore"}}`,
		`{"schema":1,"id":1,"command":{"method":"unknown"}}`,
		`{"schema":1,"id":1,"command":{"method":"restore","extra":true}}`,
		`{"schema":1,"id":1,"command":{"method":"login","username":"","password":"secret"}}`,
		`{"schema":1,"id":1,"command":{"method":"totp","code":"abc123"}}`,
		`{"schema":1,"id":1,"command":{"method":"restore","username":"u"}}`,
	}
	for _, raw := range cases {
		if _, err := decodePacket([]byte(raw)); err == nil {
			t.Fatalf("expected error for input %s", raw)
		}
	}
}

func TestDecodePacketAcceptsValidCommands(t *testing.T) {
	valid := []string{
		`{"schema":1,"id":1,"command":{"method":"restore"}}`,
		`{"schema":1,"id":2,"command":{"method":"snapshot"}}`,
		`{"schema":1,"id":3,"command":{"method":"loads"}}`,
		`{"schema":1,"id":4,"command":{"method":"sign_out"}}`,
		`{"schema":1,"id":5,"command":{"method":"totp","code":"123456"}}`,
		`{"schema":1,"id":6,"command":{"method":"login","username":"demo@example.invalid","password":"synthetic-password"}}`,
	}
	for _, raw := range valid {
		if _, err := decodePacket([]byte(raw)); err != nil {
			t.Fatalf("unexpected error for %s: %v", raw, err)
		}
	}
}

func TestOriginLockedTransportBlocksForeignHost(t *testing.T) {
	client := newHTTPClient("https://vpn-api.proton.me")
	req, _ := http.NewRequest(http.MethodGet, "https://evil.example.invalid/vpn/v2", nil)
	if _, err := client.Do(req); err == nil {
		t.Fatal("expected foreign host to be blocked")
	}
}

func TestHandoffSnapshotAndLoadsAgainstMockServer(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/auth/v4/sessions/forks/sel_123", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("x-pm-appversion") != handoffAppVersion {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"Code":         1000,
			"UID":          "uid-1",
			"UserID":       "acct-1",
			"AccessToken":  "acc-1",
			"RefreshToken": "ref-1",
		})
	})
	mux.HandleFunc("/vpn/v2", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("x-pm-uid") != "uid-1" || r.Header.Get("Authorization") != "Bearer acc-1" || r.Header.Get("x-pm-appversion") != handoffAppVersion {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"Code": 1000,
			"VPN": map[string]any{
				"Status":     2,
				"PlanName":   "vpn2024",
				"PlanTitle":  "Proton VPN Plus",
				"MaxTier":    2,
				"MaxConnect": 10,
			},
		})
	})
	mux.HandleFunc("/vpn/v1/logicals", func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"Code": 1000,
			"LogicalServers": []map[string]any{
				{
					"ID":           "srv-1",
					"Name":         "CH#10",
					"EntryCountry": "CH",
					"ExitCountry":  "CH",
					"City":         "Zurich",
					"Domain":       "node-ch-10.example.invalid",
					"Tier":         2,
					"Features":     12,
					"Status":       1,
					"Load":         22,
					"Score":        1.25,
					"Servers": []map[string]any{
						{
							"ID":              "phys-1",
							"EntryIP":         "198.51.100.10",
							"ExitIP":          "198.51.100.11",
							"Domain":          "node-ch-10.example.invalid",
							"Status":          1,
							"X25519PublicKey": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
						},
					},
				},
			},
		})
	})
	mux.HandleFunc("/vpn/v1/loads", func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"Code": 1000,
			"LogicalServers": []map[string]any{
				{"ID": "srv-1", "Load": 47, "Score": 1.85, "Status": 1},
			},
		})
	})

	srv := httptest.NewServer(mux)
	defer srv.Close()

	backend := &memBackend{}
	eng := newVPNEngine(backend, srv.URL, srv.URL)
	ctx := context.Background()

	// Stage handoff
	resAny, err := eng.handle(ctx, command{
		Method: "account_handoff",
		Handoff: &accountHandoff{
			Selector:  "sel_123",
			AccountID: "acct-1",
			Expires:   time.Now().Unix() + 60,
		},
	})
	if err != nil {
		t.Fatalf("handoff failed: %v", err)
	}
	if resAny.(result).Phase != "handoff_ready" {
		t.Fatalf("unexpected phase: %+v", resAny)
	}

	// Commit handoff
	resAny, err = eng.handle(ctx, command{Method: "commit_handoff"})
	if err != nil {
		t.Fatalf("commit failed: %v", err)
	}
	if resAny.(result).Phase != "connected" {
		t.Fatalf("unexpected commit phase: %+v", resAny)
	}
	if len(backend.data) == 0 || !strings.Contains(string(backend.data), "uid-1") {
		t.Fatal("expected session persisted to backend")
	}

	// Snapshot
	resAny, err = eng.handle(ctx, command{Method: "snapshot"})
	if err != nil {
		t.Fatalf("snapshot failed: %v", err)
	}
	snap := resAny.(result)
	if snap.Account == nil || snap.Account.MaxTier != 2 || len(snap.Servers) != 1 || snap.Servers[0].Name != "CH#10" {
		t.Fatalf("unexpected snapshot: %+v", snap)
	}
	if len(snap.Servers[0].Servers) != 1 || snap.Servers[0].Servers[0].X25519PublicKey == "" {
		t.Fatalf("expected physical server wireguard key: %+v", snap.Servers[0])
	}

	// Loads
	resAny, err = eng.handle(ctx, command{Method: "loads"})
	if err != nil {
		t.Fatalf("loads failed: %v", err)
	}
	loads := resAny.(result).Loads
	if len(loads) != 1 || loads[0].Load != 47 {
		t.Fatalf("unexpected loads: %+v", loads)
	}
}
