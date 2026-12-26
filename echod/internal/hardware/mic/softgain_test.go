//go:build (!dot && !spot && !panel) || donut || cannoli

package mic

import (
	"math"
	"testing"

	"github.com/HuskerMinion/techo5/echod/internal/config"
)

func TestSoftGainFollowsSetting(t *testing.T) {
	t.Cleanup(func() { x04gSoftGain.Store(0) })
	if got := softGain(); got != 1 {
		t.Fatalf("unset gain %v, want unity", got)
	}
	for _, c := range []struct {
		db   int
		want float64
	}{{config.DefaultMicGain, 1}, {config.DefaultMicGain + 6, 1.9953}, {config.DefaultMicGain - 20, 0.1}} {
		setSoftGain(c.db)
		if got := float64(softGain()); math.Abs(got-c.want) > 0.001 {
			t.Errorf("setting %d dB: factor %.4f, want %.4f", c.db, got, c.want)
		}
	}
}
