// Package tonsite opens TON Sites directly: TON DNS through liteservers, the site's ADNL
// address through the DHT, HTTP over RLDP (or a TON Storage bag). No HTTP gateway.
// Built for iOS with gomobile (see ../build.sh); the app falls back to Telegram's
// gateway when Fetch fails.
package tonsite

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"sync"
	"time"

	"github.com/xssnick/tonutils-go/adnl"
	"github.com/xssnick/tonutils-go/adnl/dht"
	"github.com/xssnick/tonutils-go/liteclient"
	"github.com/xssnick/tonutils-go/ton"
	"github.com/xssnick/tonutils-go/ton/dns"
	"github.com/xssnick/tonutils-proxy/proxy/transport"
	"github.com/xssnick/tonutils-storage/storage"
)

const defaultConfigURL = "https://ton.org/global.config.json"

// Response is one HTTP response from a TON Site. Headers is a JSON object of string to string.
type Response struct {
	Status  int
	Headers string
	Body    []byte
}

var (
	mu       sync.Mutex
	client   *http.Client
	starting chan struct{}
	lastErr  error
)

// Start connects to the TON network. configJSON is a global network config; empty means
// ton.org's. Safe to call repeatedly; it returns once the client is ready or failed.
func Start(configJSON string) error {
	mu.Lock()
	if client != nil {
		mu.Unlock()
		return nil
	}
	if starting != nil {
		ch := starting
		mu.Unlock()
		<-ch
		mu.Lock()
		defer mu.Unlock()
		if client != nil {
			return nil
		}
		return lastErr
	}
	ch := make(chan struct{})
	starting = ch
	mu.Unlock()

	c, err := start(configJSON)

	mu.Lock()
	client, lastErr, starting = c, err, nil
	mu.Unlock()
	close(ch)
	return err
}

// IsReady says whether Start has finished successfully.
func IsReady() bool {
	mu.Lock()
	defer mu.Unlock()
	return client != nil
}

func start(configJSON string) (*http.Client, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()

	var cfg *liteclient.GlobalConfig
	var err error
	if configJSON != "" {
		cfg = &liteclient.GlobalConfig{}
		if err = json.Unmarshal([]byte(configJSON), cfg); err != nil {
			return nil, fmt.Errorf("bad config: %w", err)
		}
	} else if cfg, err = liteclient.GetConfigFromUrl(ctx, defaultConfigURL); err != nil {
		return nil, fmt.Errorf("config: %w", err)
	}

	pool := liteclient.NewConnectionPool()
	if err = pool.AddConnectionsFromConfig(ctx, cfg); err != nil {
		return nil, fmt.Errorf("liteservers: %w", err)
	}
	api := ton.NewAPIClient(pool).WithRetry()
	root, err := dns.GetRootContractAddr(ctx, api)
	if err != nil {
		pool.Stop()
		return nil, fmt.Errorf("dns root: %w", err)
	}
	dnsClient := dns.NewDNSClient(api, root)

	listener, err := adnl.DefaultListener(":")
	if err != nil {
		pool.Stop()
		return nil, fmt.Errorf("udp: %w", err)
	}
	netMgr := adnl.NewMultiNetReader(listener)

	newGate := func(threads ...int) (*adnl.Gateway, ed25519.PrivateKey, error) {
		_, key, err := ed25519.GenerateKey(nil)
		if err != nil {
			return nil, nil, err
		}
		g := adnl.NewGatewayWithNetManager(key, netMgr)
		if err = g.StartClient(threads...); err != nil {
			return nil, nil, err
		}
		return g, key, nil
	}

	dhtGate, _, err := newGate()
	if err != nil {
		return nil, fmt.Errorf("dht gateway: %w", err)
	}
	dhtClient, err := dht.NewClientFromConfig(dhtGate, cfg)
	if err != nil {
		return nil, fmt.Errorf("dht: %w", err)
	}

	storageGate, storageKey, err := newGate(2)
	if err != nil {
		return nil, fmt.Errorf("storage gateway: %w", err)
	}
	srv := storage.NewServer(dhtClient, storageGate, storageKey, false, 1)
	store := transport.NewVirtualStorage()
	srv.SetStorage(store)

	proxyGate, _, err := newGate(2)
	if err != nil {
		return nil, fmt.Errorf("proxy gateway: %w", err)
	}
	t := transport.NewTransport(proxyGate, dhtClient, dnsClient, storage.NewConnector(srv), store)
	return &http.Client{Transport: t, Timeout: 60 * time.Second}, nil
}

// Fetch performs one request. url is http://<name>.ton/<path> (or an .adnl / .bag host).
// headersJSON is a JSON object of request headers (may be empty).
func Fetch(method, url, headersJSON string, body []byte) (*Response, error) {
	if err := Start(""); err != nil {
		return nil, err
	}
	mu.Lock()
	c := client
	mu.Unlock()

	var rd io.Reader
	if len(body) > 0 {
		rd = bytes.NewReader(body)
	}
	req, err := http.NewRequest(method, url, rd)
	if err != nil {
		return nil, err
	}
	if headersJSON != "" {
		var h map[string]string
		if json.Unmarshal([]byte(headersJSON), &h) == nil {
			for k, v := range h {
				req.Header.Set(k, v)
			}
		}
	}
	resp, err := c.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 64<<20))
	if err != nil {
		return nil, err
	}
	h := map[string]string{}
	for k, v := range resp.Header {
		if len(v) > 0 {
			h[k] = v[0]
		}
	}
	hj, _ := json.Marshal(h)
	return &Response{Status: resp.StatusCode, Headers: string(hj), Body: data}, nil
}
