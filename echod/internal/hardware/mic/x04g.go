//go:build !dot && !spot && !panel

package mic

import "github.com/HuskerMinion/techo5/echod/internal/layout"

// The stock Mi Smart Clock kernel exposes the AFE's stereo microphone
// capture as MultiMedia1 (hw:0,1). Use the software echo reference rather
// than treating either microphone as a playback loopback channel.
var x04gCapture = athenaKernel{
	micDevice:   1,
	micChannels: 2,
	micBits:     16,
	micFull:     1 << 15,
	refDevice:   -1,
	softRef:     true,
	micRates:    []int{48000},
	micPeriods:  8,
	controls: []athenaControl{
		{"O09 I03 Switch", 1},
		{"O10 I04 Switch", 1},
		{"AIN Mux", 0},       // INT ADC
		{"AIF TX Mux", 1},    // Digital MIC
		{"Left PGA Mux", 2},  // OPEN
		{"Right PGA Mux", 2}, // OPEN
	},
}

func init() {
	if layout.Board == "x04g" {
		boardKernel = &x04gCapture
	}
}
