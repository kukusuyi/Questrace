package discovery

import (
	"context"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestStableDomainAndDisabledLinux(t *testing.T) {
	a := New("aabbccddeeff", "127.0.0.1", 8080)
	b := New("aabbccddeeff", "0.0.0.0", 9090)
	if a.Status().Hostname != b.Status().Hostname {
		t.Fatal("port changed identity")
	}
	if runtime.GOOS == "linux" {
		if a.Status().State != "disabled" {
			t.Fatal("Linux enabled")
		}
		return
	}
	if a.Status().Hostname == New("112233445566", "0.0.0.0", 8080).Status().Hostname {
		t.Fatal("device collision")
	}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { a.Run(ctx); close(done) }()
	cancel()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("shutdown stalled")
	}
	if a.URL() != "" {
		t.Fatal("advertised stopped service")
	}
}

// TestDiscoveryAdvertisesSingleLocal pins the DNS-SD registration arguments
// against the suffix rule zeroconf applies to the host name. The domain is
// compared with trimDot(host) verbatim, so a trailing dot in the domain (or a
// host that does not end in the domain) makes the library append it twice and
// phones end up storing "….local.local" as their API host.
func TestDiscoveryAdvertisesSingleLocal(t *testing.T) {
	// Use a desktop-shaped fixture so the DNS-SD contract can also be
	// exercised on Linux, where New deliberately disables publishing.
	s := Status{DeviceID: "aabbccddeeff", Hostname: "questrace-mac-aabbccddeeff.local", Port: 8080}
	instance, service, domain, host := mdnsAdvertisement(s)
	if instance != "Questrace-aabbccddeeff" || service != "_questrace._tcp" {
		t.Fatalf("unexpected advertisement identity: %q %q", instance, service)
	}
	if strings.HasSuffix(domain, ".") {
		t.Fatalf("domain %q must not carry a trailing dot", domain)
	}
	trimmed := strings.Trim(host, ".")
	if !strings.HasSuffix(trimmed, domain) {
		t.Fatalf("host %q does not end in domain %q; zeroconf would append the domain again", host, domain)
	}
	if strings.HasSuffix(trimmed, ".local.local") {
		t.Fatalf("host %q advertises a doubled .local suffix", host)
	}
	if trimmed != s.Hostname {
		t.Fatalf("advertised host %q != status hostname %q", trimmed, s.Hostname)
	}
}
