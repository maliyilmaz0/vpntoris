package netbackend

import (
	"errors"
	"strings"
	"testing"
)

func TestWindowsRouteFailureUndoesOnlyAddedPrefixes(t *testing.T) {
	var calls []string
	r := NewWindowsRouter(func(name string, args ...string) ([]byte, error) {
		calls = append(calls, strings.Join(args, " "))
		if len(calls) == 2 {
			return nil, errors.New("test failure")
		}
		return nil, nil
	}, func(string) (int, error) { return 9, nil })
	if err := r.AddRoutes("VPNToris-test", []string{"192.0.2.0/24", "198.51.100.0/24"}); err == nil {
		t.Fatal("expected route failure")
	}
	if len(calls) != 3 || calls[2] != "DELETE 192.0.2.0 MASK 255.255.255.0 IF 9" {
		t.Fatal(calls)
	}
}
