// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
// Native bounded Proton VPN helper. Proton's go-proton-api owns SRP, 2FA, and token refresh.
package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	proton "github.com/ProtonMail/go-proton-api"
)

const (
	maxInput  = 64 * 1024
	maxOutput = 24 * 1024 * 1024
)

var (
	errInput  = errors.New("invalid_input")
	errState  = errors.New("invalid_state")
	errVerify = errors.New("verification_required")
)

type accountHandoff struct {
	Selector   string `json:"selector"`
	AccountID  string `json:"accountID"`
	KeyPassHex string `json:"keyPassHex"`
	Expires    int64  `json:"expires"`
}

func (h *accountHandoff) valid(now int64) bool {
	if h == nil || !forkSelectorRe.MatchString(h.Selector) || !identifierRe.MatchString(h.AccountID) ||
		h.Expires <= now || h.Expires > now+120 {
		return false
	}
	return true
}

type command struct {
	Method   string          `json:"method"`
	Handoff  *accountHandoff `json:"handoff,omitempty"`
	Username string          `json:"username,omitempty"`
	Password string          `json:"password,omitempty"`
	Code     string          `json:"code,omitempty"`
}

type packet struct {
	Schema  int     `json:"schema"`
	ID      uint64  `json:"id"`
	Command command `json:"command"`
}

type reply struct {
	Schema     int    `json:"schema"`
	ID         uint64 `json:"id"`
	Result     any    `json:"result,omitempty"`
	Failure    string `json:"failure,omitempty"`
	Diagnostic string `json:"diagnostic,omitempty"`
}

type result struct {
	Phase   string             `json:"phase,omitempty"`
	Account *vpnAccount        `json:"account,omitempty"`
	Servers []vpnLogicalServer `json:"servers,omitempty"`
	Loads   []vpnLoadUpdate    `json:"loads,omitempty"`
}

func decodePacket(line []byte) (packet, error) {
	var p packet
	d := json.NewDecoder(bytes.NewReader(line))
	d.DisallowUnknownFields()
	if len(line) > maxInput || d.Decode(&p) != nil || p.Schema != 1 || p.ID == 0 {
		return p, errInput
	}
	var extra any
	if d.Decode(&extra) != io.EOF {
		return p, errInput
	}
	c := p.Command
	if c.Method != "account_handoff" && c.Handoff != nil {
		return p, errInput
	}
	switch c.Method {
	case "login":
		if c.Username == "" || len(c.Username) > 320 || c.Password == "" || len(c.Password) > 4096 ||
			c.Code != "" || strings.ContainsAny(c.Username, "\r\n\x00") {
			return p, errInput
		}
	case "totp":
		if len(c.Code) < 6 || len(c.Code) > 8 || strings.Trim(c.Code, "0123456789") != "" ||
			c.Username != "" || c.Password != "" {
			return p, errInput
		}
	case "account_handoff":
		if !c.Handoff.valid(time.Now().Unix()) || c.Username != "" || c.Password != "" || c.Code != "" {
			return p, errInput
		}
	case "restore", "snapshot", "loads", "sign_out", "commit_handoff":
		if c.Username != "" || c.Password != "" || c.Code != "" {
			return p, errInput
		}
	default:
		return p, errInput
	}
	return p, nil
}

type vpnEngine struct {
	backend        sessionBackend
	vpnHost        string
	authHost       string
	httpClient     *http.Client
	manager        *proton.Manager
	client         *proton.Client
	session        savedSession
	awaitingTOTP   bool
	pendingSession *savedSession
	handoffExpires int64
}

func newVPNEngine(backend sessionBackend, vpnHost, authHost string) *vpnEngine {
	hc := newHTTPClient(vpnHost, authHost)
	m := proton.New(
		proton.WithHostURL(authHost),
		proton.WithAppVersion(vpnAppVersion),
		proton.WithTransport(hc.Transport),
	)
	return &vpnEngine{
		backend:    backend,
		vpnHost:    vpnHost,
		authHost:   authHost,
		httpClient: hc,
		manager:    m,
	}
}

func (e *vpnEngine) persistSession(s savedSession) error {
	if !s.valid() {
		return errStorage
	}
	b, err := json.Marshal(s)
	if err != nil {
		return errStorage
	}
	defer clear(b)
	return e.backend.Write(b)
}

func (e *vpnEngine) loadSession() (savedSession, error) {
	b, err := e.backend.Read()
	if err != nil {
		return savedSession{}, err
	}
	defer clear(b)
	var s savedSession
	if json.Unmarshal(b, &s) != nil || !s.valid() {
		return savedSession{}, errStorage
	}
	return s, nil
}

func (e *vpnEngine) managerFor(appVersion string) *proton.Manager {
	if appVersion == "" || appVersion == vpnAppVersion {
		return e.manager
	}
	return proton.New(
		proton.WithHostURL(e.authHost),
		proton.WithAppVersion(appVersion),
		proton.WithTransport(e.httpClient.Transport),
	)
}

func (e *vpnEngine) attachClient(s savedSession) {
	if e.client != nil {
		e.client.Close()
	}
	appVer := s.effectiveAppVersion()
	c := e.managerFor(appVer).NewClient(s.UID, s.AccessToken, s.RefreshToken)
	c.AddAuthHandler(func(a proton.Auth) {
		updated := savedSession{UID: a.UID, AccessToken: a.AccessToken, RefreshToken: a.RefreshToken, AppVersion: appVer}
		e.session = updated
		_ = e.persistSession(updated)
	})
	e.client = c
	e.session = s
}

func (e *vpnEngine) refreshSession(ctx context.Context) error {
	if !e.session.valid() {
		return errSessionExpired
	}
	appVer := e.session.effectiveAppVersion()
	c, auth, err := e.managerFor(appVer).NewClientWithRefresh(ctx, e.session.UID, e.session.RefreshToken)
	if err != nil {
		return errSessionExpired
	}
	updated := savedSession{UID: auth.UID, AccessToken: auth.AccessToken, RefreshToken: auth.RefreshToken, AppVersion: appVer}
	if err := e.persistSession(updated); err != nil {
		c.Close()
		return errStorage
	}
	if e.client != nil {
		e.client.Close()
	}
	c.AddAuthHandler(func(a proton.Auth) {
		u := savedSession{UID: a.UID, AccessToken: a.AccessToken, RefreshToken: a.RefreshToken, AppVersion: appVer}
		e.session = u
		_ = e.persistSession(u)
	})
	e.client = c
	e.session = updated
	return nil
}

func (e *vpnEngine) getWithRefresh(ctx context.Context, path string) ([]byte, error) {
	if !e.session.valid() {
		return nil, errState
	}
	body, _, err := doAuthenticatedGET(ctx, e.httpClient, e.vpnHost, path, e.session)
	if errors.Is(err, errSessionExpired) {
		if rerr := e.refreshSession(ctx); rerr != nil {
			return nil, rerr
		}
		body, _, err = doAuthenticatedGET(ctx, e.httpClient, e.vpnHost, path, e.session)
	}
	return body, err
}

func (e *vpnEngine) handle(ctx context.Context, c command) (any, error) {
	switch c.Method {
	case "login":
		pw := []byte(c.Password)
		defer clear(pw)
		unauthUID, unauthToken, uerr := createUnauthSession(ctx, e.httpClient, e.authHost)
		if uerr != nil {
			return nil, uerr
		}
		loginManager := proton.New(
			proton.WithHostURL(e.authHost),
			proton.WithAppVersion(vpnAppVersion),
			proton.WithTransport(&unauthHeaderTransport{
				base:  e.httpClient.Transport,
				uid:   unauthUID,
				token: unauthToken,
			}),
		)
		client, auth, err := loginManager.NewClientWithLogin(ctx, c.Username, pw)
		if err != nil {
			var apiErr *proton.APIError
			if errors.As(err, &apiErr) {
				if apiErr.Code == 9001 {
					return nil, errVerify
				}
				return nil, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "login", status: apiErr.Status, code: int(apiErr.Code)}
			}
			return nil, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "login"}
		}
		sess := savedSession{UID: auth.UID, AccessToken: auth.AccessToken, RefreshToken: auth.RefreshToken, AppVersion: vpnAppVersion}
		if auth.TwoFA.Enabled&proton.HasTOTP != 0 {
			if e.client != nil {
				e.client.Close()
			}
			e.client = client
			e.session = sess
			e.awaitingTOTP = true
			return result{Phase: "totp"}, nil
		}
		if auth.TwoFA.Enabled&proton.HasFIDO2 != 0 {
			client.Close()
			return nil, errVerify
		}
		if err := e.persistSession(sess); err != nil {
			client.Close()
			return nil, errStorage
		}
		e.client = client
		e.session = sess
		e.awaitingTOTP = false
		return result{Phase: "connected"}, nil

	case "totp":
		if !e.awaitingTOTP || e.client == nil {
			return nil, errState
		}
		if err := e.client.Auth2FA(ctx, proton.Auth2FAReq{TwoFactorCode: c.Code}); err != nil {
			return nil, errors.New("operation_failed")
		}
		if err := e.persistSession(e.session); err != nil {
			return nil, errStorage
		}
		e.awaitingTOTP = false
		return result{Phase: "connected"}, nil

	case "account_handoff":
		if e.client != nil || e.pendingSession != nil {
			return nil, &apiDiagnosticError{cause: errHandoff, stage: "handoff_state"}
		}
		if _, err := e.loadSession(); err == nil {
			return result{Phase: "locked"}, nil
		} else if !errors.Is(err, errNoSession) {
			return nil, errStorage
		}
		fork, err := consumeSessionFork(ctx, e.httpClient, e.authHost, c.Handoff.Selector)
		if err != nil {
			return nil, &apiDiagnosticError{cause: errHandoff, stage: "fork_redeem"}
		}
		if fork.UserID != c.Handoff.AccountID {
			return nil, &apiDiagnosticError{cause: errHandoff, stage: "fork_user_mismatch"}
		}
		candidate := savedSession{
			UID:          fork.UID,
			AccessToken:  fork.AccessToken,
			RefreshToken: fork.RefreshToken,
			AppVersion:   handoffAppVersion,
		}
		// Verify the forked session can access /vpn/v2 before staging it.
		if body, status, err := doAuthenticatedGET(ctx, e.httpClient, e.vpnHost, "/vpn/v2", candidate); err != nil {
			var diag *apiDiagnosticError
			if errors.As(err, &diag) {
				return nil, &apiDiagnosticError{cause: errHandoff, stage: "handoff_vpn_v2", status: diag.status, code: diag.code}
			}
			return nil, &apiDiagnosticError{cause: errHandoff, stage: "handoff_vpn_v2", status: status}
		} else if _, err := parseVPNAccount(body); err != nil {
			return nil, &apiDiagnosticError{cause: errHandoff, stage: "handoff_parse_v2", code: extractProtonCode(body)}
		}
		e.pendingSession = &candidate
		e.handoffExpires = c.Handoff.Expires
		return result{Phase: "handoff_ready"}, nil

	case "commit_handoff":
		if e.pendingSession == nil || time.Now().Unix() >= e.handoffExpires {
			e.pendingSession = nil
			e.handoffExpires = 0
			return nil, errHandoff
		}
		s := *e.pendingSession
		e.pendingSession = nil
		e.handoffExpires = 0
		if err := e.persistSession(s); err != nil {
			return nil, errStorage
		}
		e.attachClient(s)
		return result{Phase: "connected"}, nil

	case "restore":
		s, err := e.loadSession()
		if err != nil {
			if errors.Is(err, errNoSession) {
				return nil, errSessionExpired
			}
			return nil, errStorage
		}
		if !strings.HasPrefix(s.AppVersion, "macos-vpn@") {
			_ = e.backend.Delete()
			return nil, errSessionExpired
		}
		e.attachClient(s)
		// Validate the saved session (and auto-refresh if expired).
		if _, err := e.getWithRefresh(ctx, "/vpn/v2"); err != nil {
			if errors.Is(err, errSessionExpired) {
				_ = e.backend.Delete()
				return nil, errSessionExpired
			}
			return nil, err
		}
		return result{Phase: "connected"}, nil

	case "snapshot":
		accBody, err := e.getWithRefresh(ctx, "/vpn/v2")
		if err != nil {
			return nil, err
		}
		account, err := parseVPNAccount(accBody)
		if err != nil {
			return nil, &apiDiagnosticError{cause: errors.New("operation_failed"), stage: "parse_vpn_v2", code: extractProtonCode(accBody)}
		}
		logicalsPath := "/vpn/v1/logicals?WithState=1&WithEntriesForProtocols=WireGuardUDP,WireGuardTCP,WireGuardTLS"
		if account.MaxTier == 0 {
			logicalsPath += "&Tier=0"
		}
		logBody, err := e.getWithRefresh(ctx, logicalsPath)
		if err != nil {
			return nil, err
		}
		servers, err := parseLogicalServers(logBody)
		if err != nil {
			return nil, &apiDiagnosticError{cause: err, stage: "parse_logicals", code: extractProtonCode(logBody)}
		}
		return result{Phase: "connected", Account: &account, Servers: servers}, nil

	case "loads":
		body, err := e.getWithRefresh(ctx, "/vpn/v1/loads")
		if err != nil {
			return nil, err
		}
		loads, err := parseLoads(body)
		if err != nil {
			return nil, err
		}
		return result{Phase: "connected", Loads: loads}, nil

	case "sign_out":
		e.pendingSession = nil
		e.handoffExpires = 0
		e.awaitingTOTP = false
		if e.client != nil {
			_ = e.client.AuthDelete(ctx)
			e.client.Close()
			e.client = nil
		}
		e.session = savedSession{}
		if err := e.backend.Delete(); err != nil {
			return nil, errStorage
		}
		return result{Phase: "signed_out"}, nil

	default:
		return nil, errInput
	}
}

func failureCode(err error) string {
	switch {
	case errors.Is(err, errInput):
		return "invalid_input"
	case errors.Is(err, errState):
		return "invalid_state"
	case errors.Is(err, errSessionExpired):
		return "session_expired"
	case errors.Is(err, errStorage):
		return "storage_unavailable"
	case errors.Is(err, errVerify):
		return "verification_required"
	case errors.Is(err, errTooLarge):
		return "too_large"
	case errors.Is(err, errHandoff):
		return "handoff_unavailable"
	default:
		return "operation_failed"
	}
}

func main() {
	engine := newVPNEngine(keychainBackend{}, defaultVPNHost, defaultAuthHost)
	reader := bufio.NewReaderSize(os.Stdin, maxInput+1)
	writer := bufio.NewWriter(os.Stdout)

	for {
		line, err := reader.ReadBytes('\n')
		if len(line) == 0 && err != nil {
			return
		}
		line = bytes.TrimSpace(line)
		if len(line) == 0 {
			if err != nil {
				return
			}
			continue
		}
		pkt, decErr := decodePacket(line)
		var out reply
		if decErr != nil {
			out = reply{Schema: 1, ID: pkt.ID, Failure: failureCode(decErr)}
		} else {
			timeout := 45 * time.Second
			if pkt.Command.Method == "snapshot" {
				timeout = 90 * time.Second
			}
			ctx, cancel := context.WithTimeout(context.Background(), timeout)
			res, hErr := engine.handle(ctx, pkt.Command)
			cancel()
			if hErr != nil {
				diag := ""
				var de *apiDiagnosticError
				if errors.As(hErr, &de) {
					diag = de.diagnostic()
				}
				out = reply{Schema: 1, ID: pkt.ID, Failure: failureCode(hErr), Diagnostic: diag}
			} else {
				out = reply{Schema: 1, ID: pkt.ID, Result: res}
			}
		}
		encoded, mErr := json.Marshal(out)
		if mErr != nil || len(encoded) > maxOutput {
			encoded, _ = json.Marshal(reply{Schema: 1, ID: pkt.ID, Failure: "too_large"})
		}
		_, _ = writer.Write(encoded)
		_ = writer.WriteByte('\n')
		_ = writer.Flush()
		if err != nil {
			return
		}
	}
}
