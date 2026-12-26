//go:build !dot && !spot && !panel

package speaker

import (
	"math"
	"testing"

	"github.com/HuskerMinion/techo5/echod/internal/layout"
)

func TestMiClockSpeakerCurve(t *testing.T) {
	was := layout.Board
	t.Cleanup(func() { layout.Board = was })
	layout.Board = "x04g"
	if got := gainForStep(OutputSpeaker, 0); got != 0 {
		t.Errorf("step 0 gain %v, want mute", got)
	}
	top := 20 * math.Log10(float64(gainForStep(OutputSpeaker, VolumeSteps)))
	if math.Abs(top+9) > 0.01 {
		t.Errorf("top step %.2f dB, want -9", top)
	}
	prev := 0.0
	for s := 1; s <= VolumeSteps; s++ {
		g := float64(gainForStep(OutputSpeaker, s))
		if g <= prev {
			t.Errorf("step %d gain %v does not rise above %v", s, g, prev)
		}
		prev = g
	}
	layout.Board = "cronos"
	if top := 20 * math.Log10(float64(gainForStep(OutputSpeaker, VolumeSteps))); math.Abs(top+6) > 0.01 {
		t.Errorf("another board's top step %.2f dB, want -6", top)
	}
}
