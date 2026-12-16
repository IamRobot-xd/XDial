//go:build !windows

package libbox

import (
	"context"
	"crypto/x509"
	"errors"
	"net"
	"strings"
	"syscall"
	"testing"
)

func TestAndroidStartupFailureAcrossHandover(t *testing.T) {
	socket := func(err error) error { return &net.OpError{Op: "dial", Net: "tcp4", Err: err} }
	for _, tc := range []struct {
		name            string
		err             error
		stable, changed bool
	}{
		{"aborted", socket(syscall.ECONNABORTED), true, true},
		{"timeout", context.DeadlineExceeded, true, true},
		{"temporary DNS", &net.DNSError{IsTemporary: true}, true, true},
		{"unclassified dial", socket(errors.New("transport interrupted")), false, true},
		{"unclassified read", &net.OpError{Op: "read", Err: syscall.EIO}, false, true},
		{"credentials", errors.New("AnyConnect connect: Login failed"), false, false},
		{"invalid configuration", errors.New("invalid profile"), false, false},
		{"unknown non-network", errors.New("unknown"), false, false},
		{"permission", socket(syscall.EACCES), false, false},
		{"operation prohibited", socket(syscall.EPERM), false, false},
		{"certificate", socket(x509.UnknownAuthorityError{}), false, false},
		{"cancelled", socket(context.Canceled), false, false},
		{"invalid endpoint", socket(&net.AddrError{Err: "invalid port"}), false, false},
		{"no such host", socket(&net.DNSError{IsNotFound: true}), false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			l := New(nil)
			l.vpn = &startTestVPNClient{connectErr: tc.err}
			l.SetNetworkInterfaces(switchNetworkInterfaces)
			l.SetDefaultInterface("test0", 1)
			start := l.StartAndroidSessionResult(androidVPNLookupProfile, "{}", androidLookupFunc(func(_ string, answer *AndroidServerAnswer) AndroidLookupCancel {
				answer.Success("192.0.2.1")
				return nil
			}))
			if !strings.Contains(start.Message, "anyconnect dial:") {
				t.Fatalf("did not reach VPN dial: %s", start.Message)
			}
			rule := startupResult("", redactedFailure{"rule download failed", tc.err})
			for _, r := range []*StartupResult{start, rule} {
				if r.Retryable != tc.stable || (r.Retryable || r.RetryOnNetworkChange) != tc.changed {
					t.Fatalf("stable=%v retry only on change=%v", r.Retryable, r.RetryOnNetworkChange)
				}
			}
		})
	}
}
