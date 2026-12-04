// Copyright (c) 2026 ProtonX contributors. SPDX-License-Identifier: GPL-3.0-or-later
package main

import (
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const (
	defaultVPNHost    = "https://vpn-api.proton.me"
	defaultAuthHost   = "https://vpn-api.proton.me"
	vpnAppVersion     = "macos-vpn@4.12.0"
	handoffAppVersion = "macos-vpn@4.12.0"
	vpnUserAgent      = "ProtonX-VPN/0.1"
)

type unauthHeaderTransport struct {
	base  http.RoundTripper
	uid   string
	token string
}

func (t *unauthHeaderTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	clone := req.Clone(req.Context())
	if clone.Header.Get("Authorization") == "" && t.uid != "" && t.token != "" {
		clone.Header.Set("x-pm-uid", t.uid)
		clone.Header.Set("Authorization", "Bearer "+t.token)
	}
	return t.base.RoundTrip(clone)
}

type originLockedTransport struct {
	allowedHosts map[string]struct{}
	allowHTTP    bool
	base         *http.Transport
}

func newHardenedTransport(allowedURLs ...string) *originLockedTransport {
	hosts := make(map[string]struct{}, len(allowedURLs))
	allowHTTP := false
	for _, raw := range allowedURLs {
		u, err := url.Parse(raw)
		if err != nil || u.Host == "" {
			continue
		}
		hosts[strings.ToLower(u.Host)] = struct{}{}
		// Only allow plaintext HTTP for loopback test servers.
		if u.Scheme == "http" && (strings.HasPrefix(u.Host, "127.0.0.1:") || strings.HasPrefix(u.Host, "[::1]:")) {
			allowHTTP = true
		}
	}
	base := &http.Transport{
		Proxy: nil,
		DialContext: (&net.Dialer{
			Timeout:   15 * time.Second,
			KeepAlive: 30 * time.Second,
		}).DialContext,
		ForceAttemptHTTP2:     true,
		MaxIdleConns:          8,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   15 * time.Second,
		ExpectContinueTimeout: 2 * time.Second,
		TLSClientConfig: &tls.Config{
			MinVersion: tls.VersionTLS12,
		},
	}
	return &originLockedTransport{allowedHosts: hosts, allowHTTP: allowHTTP, base: base}
}

func (t *originLockedTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.URL == nil {
		return nil, errors.New("invalid request url")
	}
	scheme := strings.ToLower(req.URL.Scheme)
	if scheme != "https" && !(t.allowHTTP && scheme == "http") {
		return nil, errors.New("disallowed scheme")
	}
	if _, ok := t.allowedHosts[strings.ToLower(req.URL.Host)]; !ok {
		return nil, errors.New("disallowed host")
	}
	return t.base.RoundTrip(req)
}

func newHTTPClient(allowedURLs ...string) *http.Client {
	return &http.Client{
		Timeout:   90 * time.Second,
		Transport: newHardenedTransport(allowedURLs...),
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return errors.New("redirect refused")
		},
	}
}
