package libbox

import (
	"errors"
	"fmt"
	"net/url"
	"strings"
	"testing"
)

func TestStartupDetailKeepsCauseWithoutSecrets(t *testing.T) {
	cause := &url.Error{Op: "Get", URL: "https://user:pw@rules.example.com/path?token=abc", Err: errors.New("remote host could not be resolved")}
	err := redactedFailure{`rule set "cn" is unavailable and has no valid local copy`, redactedFailure{"protected resource fetch failed", cause}}
	result := startupResult("", err)
	want := `rule set "cn" is unavailable and has no valid local copy: protected resource fetch failed: Get "https://rules.example.com": remote host could not be resolved`
	if result.Detail != want {
		t.Fatalf("detail = %q, want %q", result.Detail, want)
	}
	if strings.Contains(result.Message, "resolved") {
		t.Fatalf("redacted message changed: %q", result.Message)
	}
}

func TestStartupDetailDoesNotRepeatQuotedCause(t *testing.T) {
	result := startupResult("", fmt.Errorf("start failed: %w", errors.New("address in use")))
	if result.Detail != "start failed: address in use" {
		t.Fatalf("detail = %q", result.Detail)
	}
}

func TestDescribeFailureMasksCredentials(t *testing.T) {
	got := DescribeFailure(`login password=hunter2 auth_key: tskey-auth-abc123 Authorization: Bearer xyz ss://c2VjcmV0@node.example.com:443#n`)
	for _, secret := range []string{"hunter2", "abc123", "xyz", "c2VjcmV0"} {
		if strings.Contains(got, secret) {
			t.Fatalf("secret %q survived: %q", secret, got)
		}
	}
}
