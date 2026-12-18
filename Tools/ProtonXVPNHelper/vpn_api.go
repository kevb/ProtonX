// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"
)

const (
	maxHTTPBodyBytes  = 32 * 1024 * 1024
	maxLogicalServers = 25000
)

type apiDiagnosticError struct {
	cause  error
	stage  string
	status int
	code   int
}

func (e *apiDiagnosticError) Error() string {
	return e.cause.Error()
}

func (e *apiDiagnosticError) Unwrap() error {
	return e.cause
}

func (e *apiDiagnosticError) diagnostic() string {
	return formatDiagnostic(e.stage, e.status, e.code)
}

func formatDiagnostic(stage string, status, code int) string {
	var b strings.Builder
	b.WriteString("stage=")
	b.WriteString(stage)
	if status > 0 {
		b.WriteString(" http=")
		b.WriteString(itoa(status))
	}
	if code != 0 {
		b.WriteString(" code=")
		b.WriteString(itoa(code))
	}
	return b.String()
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var buf [20]byte
	i := len(buf)
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		buf[i] = '-'
	}
	return string(buf[i:])
}

func extractProtonCode(body []byte) int {
	var env struct {
		Code int `json:"Code"`
	}
	if json.Unmarshal(body, &env) == nil {
		return env.Code
	}
	return 0
}

var (
	errSessionExpired = errors.New("session_expired")
	errTooLarge       = errors.New("too_large")
	errHandoff        = errors.New("handoff_unavailable")
	forkSelectorRe    = regexp.MustCompile(`^[A-Za-z0-9_=-]{1,512}$`)
	identifierRe      = regexp.MustCompile(`^[A-Za-z0-9_=-]{1,128}$`)
)

type savedSession struct {
	UID          string `json:"uid"`
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken"`
	AppVersion   string `json:"appVersion,omitempty"`
}

func (s savedSession) effectiveAppVersion() string {
	if s.AppVersion != "" {
		return s.AppVersion
	}
	return vpnAppVersion
}

func (s savedSession) valid() bool {
	return s.UID != "" && len(s.UID) <= 128 &&
		s.AccessToken != "" && len(s.AccessToken) <= 8192 &&
		s.RefreshToken != "" && len(s.RefreshToken) <= 8192
}

type vpnAccount struct {
	PlanName   string `json:"planName"`
	PlanTitle  string `json:"planTitle"`
	MaxTier    int    `json:"maxTier"`
	MaxConnect int    `json:"maxConnect"`
	Status     int    `json:"status"`
}

type vpnPhysicalServer struct {
	ID              string `json:"id"`
	EntryIP         string `json:"entryIP"`
	ExitIP          string `json:"exitIP"`
	Domain          string `json:"domain"`
	Status          int    `json:"status"`
	X25519PublicKey string `json:"x25519PublicKey,omitempty"`
}

type vpnLogicalServer struct {
	ID           string              `json:"id"`
	Name         string              `json:"name"`
	EntryCountry string              `json:"entryCountry"`
	ExitCountry  string              `json:"exitCountry"`
	City         string              `json:"city,omitempty"`
	Domain       string              `json:"domain"`
	Tier         int                 `json:"tier"`
	Features     int                 `json:"features"`
	Status       int                 `json:"status"`
	Load         int                 `json:"load"`
	Score        float64             `json:"score"`
	Servers      []vpnPhysicalServer `json:"servers"`
}

type vpnLoadUpdate struct {
	ID     string  `json:"id"`
	Load   int     `json:"load"`
	Score  float64 `json:"score"`
	Status int     `json:"status"`
}

type forkResult struct {
	UID          string
	UserID       string
	AccessToken  string
	RefreshToken string
}

func createUnauthSession(ctx context.Context, client *http.Client, baseURL string) (string, string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(baseURL, "/")+"/auth/v4/sessions", strings.NewReader("{}"))
	if err != nil {
		return "", "", err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("x-pm-appversion", vpnAppVersion)
	req.Header.Set("User-Agent", vpnUserAgent)
	resp, err := client.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 32769))
	defer clear(body)
	if err != nil || len(body) > 32768 {
		return "", "", &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "unauth_session", status: resp.StatusCode}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", "", &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "unauth_session", status: resp.StatusCode, code: extractProtonCode(body)}
	}
	var wire struct {
		Code        int    `json:"Code"`
		UID         string `json:"UID"`
		AccessToken string `json:"AccessToken"`
	}
	if json.Unmarshal(body, &wire) != nil || wire.Code != 1000 || wire.UID == "" || wire.AccessToken == "" {
		return "", "", &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "unauth_session", status: resp.StatusCode, code: wire.Code}
	}
	return wire.UID, wire.AccessToken, nil
}

func consumeSessionFork(ctx context.Context, client *http.Client, origin, selector string) (forkResult, error) {
	var out forkResult
	if !forkSelectorRe.MatchString(selector) {
		return out, errHandoff
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(origin, "/")+"/auth/v4/sessions/forks/"+selector, nil)
	if err != nil {
		return out, errHandoff
	}
	req.Header.Set("x-pm-appversion", handoffAppVersion)
	req.Header.Set("User-Agent", vpnUserAgent)
	resp, err := client.Do(req)
	if err != nil {
		return out, errHandoff
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 32769))
	defer clear(data)
	if err != nil || len(data) > 32768 || resp.StatusCode != http.StatusOK {
		return out, errHandoff
	}
	var wire struct {
		Code         int     `json:"Code"`
		UID          string  `json:"UID"`
		UserID       string  `json:"UserID"`
		AccessToken  string  `json:"AccessToken"`
		RefreshToken string  `json:"RefreshToken"`
		Payload      *string `json:"Payload"`
	}
	if json.Unmarshal(data, &wire) != nil || wire.Code != 1000 ||
		wire.UID == "" || len(wire.UID) > 128 ||
		wire.UserID == "" || len(wire.UserID) > 128 ||
		wire.AccessToken == "" || len(wire.AccessToken) > 8192 ||
		wire.RefreshToken == "" || len(wire.RefreshToken) > 8192 ||
		(wire.Payload != nil && *wire.Payload != "") {
		return out, errHandoff
	}
	return forkResult{
		UID:          wire.UID,
		UserID:       wire.UserID,
		AccessToken:  wire.AccessToken,
		RefreshToken: wire.RefreshToken,
	}, nil
}

func cleanStagePath(path string) string {
	if i := strings.IndexByte(path, '?'); i >= 0 {
		path = path[:i]
	}
	return strings.Trim(strings.ReplaceAll(strings.ToLower(path), "/", "_"), "_")
}

func doAuthenticatedGET(ctx context.Context, client *http.Client, baseURL, path string, sess savedSession) ([]byte, int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(baseURL, "/")+path, nil)
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("x-pm-uid", sess.UID)
	req.Header.Set("Authorization", "Bearer "+sess.AccessToken)
	req.Header.Set("x-pm-appversion", sess.effectiveAppVersion())
	req.Header.Set("User-Agent", vpnUserAgent)
	if strings.HasPrefix(path, "/vpn/v1/logicals") {
		req.Header.Set("If-Modified-Since", "Thu, 01 Jan 1970 00:00:00 GMT")
	}

	resp, err := client.Do(req)
	if err != nil {
		stage := "net_do_" + cleanStagePath(path)
		if errors.Is(err, context.DeadlineExceeded) {
			stage = "timeout_do_" + cleanStagePath(path)
		}
		return nil, 0, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: stage}
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, maxHTTPBodyBytes+1))
	if err != nil {
		stage := "net_read_" + cleanStagePath(path)
		if errors.Is(err, context.DeadlineExceeded) {
			stage = "timeout_read_" + cleanStagePath(path)
		}
		return nil, resp.StatusCode, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: stage, status: resp.StatusCode}
	}
	if len(body) > maxHTTPBodyBytes {
		return nil, resp.StatusCode, errTooLarge
	}
	if resp.StatusCode == http.StatusUnauthorized {
		return nil, resp.StatusCode, &apiDiagnosticError{cause: errSessionExpired, stage: cleanStagePath(path), status: resp.StatusCode, code: extractProtonCode(body)}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, resp.StatusCode, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: cleanStagePath(path), status: resp.StatusCode, code: extractProtonCode(body)}
	}
	return body, resp.StatusCode, nil
}

func parseVPNAccount(body []byte) (vpnAccount, error) {
	var wire struct {
		Code int `json:"Code"`
		VPN  struct {
			Status     int    `json:"Status"`
			PlanName   string `json:"PlanName"`
			PlanTitle  string `json:"PlanTitle"`
			MaxTier    int    `json:"MaxTier"`
			MaxConnect int    `json:"MaxConnect"`
		} `json:"VPN"`
	}
	if err := json.Unmarshal(body, &wire); err != nil || wire.Code != 1000 {
		return vpnAccount{}, errors.New("operation_failed")
	}
	maxTier := wire.VPN.MaxTier
	if maxTier < 0 {
		maxTier = 0
	}
	maxConnect := wire.VPN.MaxConnect
	if maxConnect < 0 {
		maxConnect = 0
	}
	return vpnAccount{
		PlanName:   truncateString(wire.VPN.PlanName, 64),
		PlanTitle:  truncateString(wire.VPN.PlanTitle, 96),
		MaxTier:    maxTier,
		MaxConnect: maxConnect,
		Status:     wire.VPN.Status,
	}, nil
}

func parseLogicalServers(body []byte) ([]vpnLogicalServer, error) {
	var wire struct {
		Code           int `json:"Code"`
		LogicalServers []struct {
			ID           string  `json:"ID"`
			Name         string  `json:"Name"`
			EntryCountry string  `json:"EntryCountry"`
			ExitCountry  string  `json:"ExitCountry"`
			City         *string `json:"City"`
			Domain       string  `json:"Domain"`
			Tier         int     `json:"Tier"`
			Features     int     `json:"Features"`
			Status       int     `json:"Status"`
			Load         int     `json:"Load"`
			Score        float64 `json:"Score"`
			Servers      []struct {
				ID               string `json:"ID"`
				EntryIP          string `json:"EntryIP"`
				ExitIP           string `json:"ExitIP"`
				Domain           string `json:"Domain"`
				Status           int    `json:"Status"`
				X25519PublicKey  string `json:"X25519PublicKey"`
				EntryPerProtocol map[string]struct {
					IPv4 string `json:"IPv4"`
				} `json:"EntryPerProtocol"`
			} `json:"Servers"`
		} `json:"LogicalServers"`
	}
	if err := json.Unmarshal(body, &wire); err != nil || wire.Code != 1000 {
		return nil, errors.New("operation_failed")
	}
	if len(wire.LogicalServers) > maxLogicalServers {
		return nil, errTooLarge
	}
	out := make([]vpnLogicalServer, 0, len(wire.LogicalServers))
	for _, s := range wire.LogicalServers {
		if s.ID == "" || s.Name == "" || len(s.ExitCountry) != 2 || len(s.EntryCountry) != 2 {
			continue
		}
		city := ""
		if s.City != nil {
			city = truncateString(*s.City, 96)
		}
		load := s.Load
		if load < 0 {
			load = 0
		} else if load > 100 {
			load = 100
		}
		score := s.Score
		if score < 0 {
			score = 0
		}
		var phys []vpnPhysicalServer
		var fallback *vpnPhysicalServer
		for _, p := range s.Servers {
			if p.ID == "" {
				continue
			}
			entryIP := truncateString(p.EntryIP, 64)
			if entryIP == "" {
				for _, proto := range []string{"WireGuardUDP", "WireGuardTCP", "WireGuardTLS"} {
					if ep, ok := p.EntryPerProtocol[proto]; ok && ep.IPv4 != "" {
						entryIP = truncateString(ep.IPv4, 64)
						break
					}
				}
			}
			entry := vpnPhysicalServer{
				ID:              truncateString(p.ID, 128),
				EntryIP:         entryIP,
				ExitIP:          truncateString(p.ExitIP, 64),
				Domain:          truncateString(p.Domain, 255),
				Status:          p.Status,
				X25519PublicKey: truncateString(p.X25519PublicKey, 64),
			}
			if p.Status > 0 && entry.X25519PublicKey != "" {
				phys = []vpnPhysicalServer{entry}
				break
			}
			if fallback == nil || (fallback.Status <= 0 && p.Status > 0) {
				copyEntry := entry
				fallback = &copyEntry
			}
		}
		if len(phys) == 0 && fallback != nil {
			phys = []vpnPhysicalServer{*fallback}
		}
		out = append(out, vpnLogicalServer{
			ID:           truncateString(s.ID, 128),
			Name:         truncateString(s.Name, 128),
			EntryCountry: strings.ToUpper(s.EntryCountry),
			ExitCountry:  strings.ToUpper(s.ExitCountry),
			City:         city,
			Domain:       truncateString(s.Domain, 255),
			Tier:         s.Tier,
			Features:     s.Features,
			Status:       s.Status,
			Load:         load,
			Score:        score,
			Servers:      phys,
		})
	}
	return out, nil
}

func parseLoads(body []byte) ([]vpnLoadUpdate, error) {
	var wire struct {
		Code           int `json:"Code"`
		LogicalServers []struct {
			ID     string  `json:"ID"`
			Load   int     `json:"Load"`
			Score  float64 `json:"Score"`
			Status int     `json:"Status"`
		} `json:"LogicalServers"`
	}
	if err := json.Unmarshal(body, &wire); err != nil || wire.Code != 1000 {
		return nil, errors.New("operation_failed")
	}
	if len(wire.LogicalServers) > maxLogicalServers {
		return nil, errTooLarge
	}
	out := make([]vpnLoadUpdate, 0, len(wire.LogicalServers))
	for _, s := range wire.LogicalServers {
		if s.ID == "" {
			continue
		}
		load := s.Load
		if load < 0 {
			load = 0
		} else if load > 100 {
			load = 100
		}
		score := s.Score
		if score < 0 {
			score = 0
		}
		out = append(out, vpnLoadUpdate{
			ID:     truncateString(s.ID, 128),
			Load:   load,
			Score:  score,
			Status: s.Status,
		})
	}
	return out, nil
}

func truncateString(s string, maxLen int) string {
	s = strings.TrimSpace(s)
	if len(s) <= maxLen {
		return s
	}
	return s[:maxLen]
}
