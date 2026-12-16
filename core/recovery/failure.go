// Package recovery owns connection intent and retry decisions across hosts.
package recovery

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"syscall"
)

// Classification is based solely on typed causes. sslcon's untyped auth and
// configuration failures intentionally stay terminal until it exposes a typed
// contract; an unknown string must never start an automatic retry loop.
func terminal(err error) bool {
	if err == nil || errors.Is(err, context.Canceled) || errors.Is(err, syscall.EACCES) || errors.Is(err, syscall.EPERM) {
		return true
	}
	var verification *tls.CertificateVerificationError
	var unknownAuthority x509.UnknownAuthorityError
	var invalid x509.CertificateInvalidError
	var hostname x509.HostnameError
	return errors.As(err, &verification) || errors.As(err, &unknownAuthority) || errors.As(err, &invalid) || errors.As(err, &hostname)
}

// RetryOnNetworkChange allows an otherwise unclassified socket failure to be
// retried only if its original path changed. Never infer a network failure from
// an opaque protocol message: it may be a gateway rejecting credentials.
func RetryOnNetworkChange(err error) bool {
	var op *net.OpError
	var addr *net.AddrError
	var dns *net.DNSError
	var invalid net.InvalidAddrError
	if terminal(err) || errors.As(err, &addr) || errors.As(err, &invalid) ||
		errors.As(err, &dns) && dns.IsNotFound {
		return false
	}
	return errors.As(err, &op) && (op.Op == "dial" || op.Op == "read" || op.Op == "write")
}

func IsTransient(err error) bool {
	if terminal(err) {
		return false
	}
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
		return true
	}
	var networkError net.Error
	if errors.As(err, &networkError) && (networkError.Timeout() || networkError.Temporary()) {
		return true
	}
	// ECONNABORTED: Android destroys sockets bound to a departed network, so a
	// dial racing an Underlay loss surfaces as "software caused connection abort".
	for _, cause := range []error{syscall.ECONNRESET, syscall.ECONNREFUSED, syscall.ECONNABORTED, syscall.ENETUNREACH, syscall.EHOSTUNREACH, syscall.ETIMEDOUT, syscall.ENETDOWN, syscall.EPIPE} {
		if errors.Is(err, cause) {
			return true
		}
	}
	return false
}
