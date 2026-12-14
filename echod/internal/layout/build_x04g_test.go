//go:build x04g && !dot && !spot && !panel

package layout

import "testing"

func TestX04GBuildSelectsTheClock(t *testing.T) {
	if Board != "x04g" || !X04G() || StateDir != "/data/techo5-linux/state" {
		t.Fatalf("x04g build selected board %q and state directory %q", Board, StateDir)
	}
}
