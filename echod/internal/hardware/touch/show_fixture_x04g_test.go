//go:build x04g && !dot && !spot && !panel

package touch

import "testing"

func showTouchFixture(t *testing.T) {
	t.Helper()
	w, h, rw, rh, landscape := Width, Height, rawFallbackW, rawFallbackH, reportsLandscape
	Width, Height, rawFallbackW, rawFallbackH, reportsLandscape = 960, 480, 480, 960, false
	t.Cleanup(func() { Width, Height, rawFallbackW, rawFallbackH, reportsLandscape = w, h, rw, rh, landscape })
}

func TestX04GTouchGeometry(t *testing.T) {
	if Width != 800 || Height != 480 || !reportsLandscape {
		t.Fatalf("X04G geometry = %dx%d, landscape=%v", Width, Height, reportsLandscape)
	}
}
