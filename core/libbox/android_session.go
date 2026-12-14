package libbox

import (
	"fmt"
	"strings"

	"github.com/kafeifei/xdial/core/config"
)

// StartAndroidSession selects the effective protocol from the shared Profile.
// The host supplies TUN/protection/interface facts before calling it. Credentials
// remain in memory; no platform UI duplicates active-Line selection rules.
func (l *Libbox) StartAndroidSession(profileJSON, configJSON string, resolver AndroidServerResolver) error {
	profile, err := config.ParseRuntimeProfile([]byte(profileJSON))
	if err != nil {
		return err
	}
	if _, err = config.BuildConnectionPlan(profile); err != nil {
		return err
	}
	line := profile.ActiveVPNLine()
	tail, err := config.ActiveTailscaleLine(profile)
	if err != nil {
		return err
	}
	tailID, tailIdentity := "", ""
	if tail != nil {
		tailID = tail.ID
		tailIdentity, err = lineRuntimeIdentity(profile, tail)
		if err != nil {
			return err
		}
	}
	if tail != nil {
		if err = validateAndroidTailscaleTransport(configJSON, tailID, tailIdentity); err != nil {
			return err
		}
	}
	if line == nil {
		if tail != nil {
			return l.StartStandaloneWithTailscaleLineID(tailID, tailIdentity, configJSON)
		}
		return l.StartStandalone(configJSON)
	}
	if strings.TrimSpace(line.VPNServer) == "" || strings.TrimSpace(line.VPNUsername) == "" || line.VPNPassword == "" {
		return fmt.Errorf("AnyConnect credentials are missing")
	}
	address, err := l.resolveAndroidServer(line.VPNServer, resolver)
	if err != nil {
		return err
	}
	identity, err := lineRuntimeIdentity(profile, line)
	if err != nil {
		return err
	}
	return l.StartResolvedWithLineRuntimes(line.VPNServer, address, line.VPNUsername, line.VPNPassword, line.AllowInsecure, identity, tailID, tailIdentity, configJSON)
}

func (l *Libbox) StartAndroidSessionResult(profileJSON, configJSON string, resolver AndroidServerResolver) *StartupResult {
	return startupResult("", l.StartAndroidSession(profileJSON, configJSON, resolver))
}
