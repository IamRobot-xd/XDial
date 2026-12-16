package libbox

import (
	"context"
	"encoding/json"
	"sync"
	"time"

	"github.com/kafeifei/xdial/core/recovery"
	mDNS "github.com/miekg/dns"
)

// Probe a fixed public address over both exact outbounds, independently of
// the tunnel's resolver. Never replay a user's question outside its Line.
// A valid DNS response (including NXDOMAIN) is proof of resolver reachability.
type lineProof struct{ direct, vpn, dns error }

func (p lineProof) verdict(passive bool) string {
	if p.dns == nil && p.vpn == nil {
		return ""
	}
	if p.direct != nil && p.dns != nil {
		return "waiting"
	}
	if isDiagnosticTimeoutError(p.dns) && (passive || recovery.IsTransient(p.vpn)) {
		return "unavailable"
	}
	return "slow"
}

func (l *Libbox) healthProof(ctx context.Context, r *enterpriseResolver) lineProof {
	var p lineProof
	var wg sync.WaitGroup
	check := func(tag string) error {
		out, work, release, _, err := l.borrowRunningOutbound(tag, 4000)
		if err != nil {
			return err
		}
		defer release()
		work, cancel := context.WithCancel(work)
		defer cancel()
		stop := context.AfterFunc(ctx, cancel)
		defer stop()
		l.mu.Lock()
		probe := l.probeOutboundAddressFunc
		l.mu.Unlock()
		if probe == nil {
			probe = probeOutboundAddress
		}
		_, err = probe(work, out, outboundAddressProbeEndpointsByFamily["ipv4"][0], 1)
		return err
	}
	wg.Go(func() { p.direct = check("direct") })
	wg.Go(func() { p.vpn = check("vpn") })
	wg.Go(func() {
		work, cancel := context.WithTimeout(ctx, 4*time.Second)
		defer cancel()
		request := new(mDNS.Msg).SetQuestion("checkip.amazonaws.com.", mDNS.TypeA)
		wire, err := request.Pack()
		if err != nil {
			p.dns = err
			return
		}
		response, err := r.race(work, wire, request, false)
		p.dns = err
		if response != nil && response.Rcode == mDNS.RcodeServerFailure {
			p.dns = errMobileDNSFailed
		}
	})
	wg.Wait()
	return p
}

func (l *Libbox) checkLine(ctx context.Context, line *anyConnectLineRuntime, r *enterpriseResolver, reason string) {
	defer l.finishHealthCheck(ctx, line, reason)
	// Coalesce interface churn. A later binding cancels the old batch.
	if reason == "network-change" && !waitHealth(ctx, 500*time.Millisecond) {
		return
	}
	gate := l.recoveryGate.state()
	if !gate.open {
		line.setHealth(ctx, r, "waiting")
		return
	}
	waited := false
	for attempt := 0; attempt < 2; attempt++ {
		if ctx.Err() != nil || !l.recoveryGate.state().open {
			return
		}
		state := l.healthProof(ctx, r).verdict(reason == "dns-timeout")
		if !line.setHealth(ctx, r, state) || state == "" || state == "slow" {
			return
		}
		if state == "waiting" {
			if waited || !waitHealth(ctx, 5*time.Second) {
				return
			}
			// A new direct success needs two fresh tunnel failures.
			waited = true
			attempt = -1
			continue
		}
		if attempt == 0 && !waitHealth(ctx, time.Second) {
			return
		}
	}
	start := time.Now()
	work := l.beginHealthRecovery(ctx, line, r, gate.closures, reason, start)
	if work == nil {
		return
	}
	select {
	case <-ctx.Done():
		return
	case <-work.done:
	}
	line.mu.RLock()
	current := line.dns
	line.mu.RUnlock()
	state := "unavailable"
	if !l.recoveryGate.state().open {
		state = "waiting"
	} else if work.err == nil && current != nil && ctx.Err() == nil {
		state = l.healthProof(ctx, current).verdict(true)
	}
	line.mu.Lock()
	defer line.mu.Unlock()
	h := &line.health
	if h.ctx != ctx || line.dns != current {
		return
	}
	if h.successes >= 2 && work.err == nil && current != nil {
		state = ""
	}
	h.state = state
	h.recoveryMS = time.Since(start).Milliseconds()
	h.nextRecovery = time.Now().Add(time.Minute)
	h.result = "failed"
	if state == "" {
		h.result = "ok"
		h.failures = 0
	}
}

// Publish a check independently of line_connected (protocol handshake).
// Callbacks may reenter Stop or Diagnostics, so release all locks first.
func (l *Libbox) finishHealthCheck(ctx context.Context, line *anyConnectLineRuntime, reason string) {
	l.mu.Lock()
	line.mu.Lock()
	h := &line.health
	if h.ctx != ctx || ctx.Err() != nil || l.anyConnectLine != line || !l.running || l.cleaning {
		line.mu.Unlock()
		l.mu.Unlock()
		return
	}
	h.checking = false
	h.nextCheck = time.Now().Add(10 * time.Second)
	state, cb := h.state, l.cb
	line.mu.Unlock()
	l.mu.Unlock()
	if cb == nil {
		return
	}
	if state == "" {
		state = "ok"
	}
	payload, _ := json.Marshal(map[string]any{
		"status": "line_health", "line_type": "vpn", "health": state, "reason": reason,
		"attempt": 0, "max_attempts": maxAnyConnectReconnectAttempts,
	})
	cb.OnStatusChanged(string(payload))
}

func waitHealth(ctx context.Context, d time.Duration) bool {
	select {
	case <-ctx.Done():
		return false
	case <-time.After(d):
		return true
	}
}

func (line *anyConnectLineRuntime) setHealth(ctx context.Context, r *enterpriseResolver, state string) bool {
	line.mu.Lock()
	defer line.mu.Unlock()
	h := &line.health
	if ctx.Err() != nil || h.ctx != ctx || r != line.dns {
		return false
	}
	if h.successes >= 2 && state != "" {
		h.state = ""
		return false
	}
	h.state = state
	if state == "" {
		h.failures = 0
	}
	return true
}

// Commit the repair decision under the same locks as switch publication
// and session replacement. Never tear down a new session for old evidence.
func (l *Libbox) beginHealthRecovery(ctx context.Context, line *anyConnectLineRuntime, r *enterpriseResolver, closures uint64, reason string, now time.Time) *anyConnectRecovery {
	l.mu.Lock()
	defer l.mu.Unlock()
	c := l.activeAnyConnectCapability
	gate := l.recoveryGate.state()
	if !gate.open || gate.closures != closures || !l.running || l.cleaning ||
		l.switchPreparing || l.preparedSwitch != nil || l.switchCommitInProgress ||
		c == nil || l.anyConnectLine != line {
		return nil
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.stopped || c.recovery != nil || c.ownerCtx == nil || c.ownerCtx.Err() != nil ||
		c.line != line || c.session == nil || c.bridge == nil {
		return nil
	}
	if c.networkManaged && (l.activeNetworkReadiness == nil || l.activeNetworkReadiness.epoch != l.networkEpoch || c.networkEpoch != l.networkEpoch) {
		return nil
	}
	line.mu.Lock()
	defer line.mu.Unlock()
	h := &line.health
	if ctx.Err() != nil || h.ctx != ctx || r != line.dns || h.successes >= 2 || now.Before(h.nextRecovery) {
		return nil
	}
	h.nextRecovery = now.Add(time.Minute)
	h.state, h.reason, h.result, h.recoveryMS = "recovering", reason, "", 0
	return c.startRecoveryLocked()
}
