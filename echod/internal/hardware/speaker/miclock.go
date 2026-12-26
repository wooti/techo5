//go:build !dot && !spot && !panel

package speaker

import "github.com/HuskerMinion/techo5/echod/internal/layout"

// The Xiaomi Mi Smart Clock has no vendor tuning to read: its /vendor holds no audio-algorithms, so
// it plays untuned by design and the missing files are not an error.
func init() {
	if layout.X04G() {
		DriverTuning = false
	}
}
