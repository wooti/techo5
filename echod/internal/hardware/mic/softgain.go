//go:build (!dot && !spot && !panel) || donut || cannoli

package mic

import (
	"log/slog"
	"math"
	"sync/atomic"

	"github.com/HuskerMinion/techo5/echod/internal/config"
)

// x04gSoftGain is the factor applied to the microphones after conversion, as float32 bits; zero means
// unity. The Mi Smart Clock has no analog gain to move: its capture route is digital, and the one PGA
// control in the mixer (PGA Capture Volume) does nothing to it, measured on a unit by stepping it from
// 0 to +18 dB over a quiet room, which moved the noise floor by under 1 dB. The converter's own gain
// is behind the kernel's driver with no control in userspace. The microphone gain setting moves this
// instead, with the default of 20 dB at unity, so the sound a unit had before is the sound it keeps.
var x04gSoftGain atomic.Uint32

func softGain() float32 {
	if b := x04gSoftGain.Load(); b != 0 {
		return math.Float32frombits(b)
	}
	return 1
}

// setSoftGain makes the gain setting the factor, db being the setting and config.DefaultMicGain unity.
func setSoftGain(db int) {
	x04gSoftGain.Store(math.Float32bits(float32(math.Pow(10, float64(db-config.DefaultMicGain)/20))))
	slog.Info("microphone gain", "db", db, "software", db-config.DefaultMicGain)
}
