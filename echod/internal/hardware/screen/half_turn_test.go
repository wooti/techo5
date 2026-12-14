//go:build !dot && !spot && !panel

package screen

import (
	"bytes"
	"image"
	"testing"
)

func TestHalfTurnAppliesToCanvasAndVideo(t *testing.T) {
	wasTurned, wasRotated := halfTurn, rotated
	t.Cleanup(func() { halfTurn, rotated = wasTurned, wasRotated })
	halfTurn, rotated = true, true
	canvas := image.NewRGBA(image.Rect(0, 0, 3, 2))
	copy(canvas.Pix, []byte{1, 0, 0, 255, 2, 0, 0, 255, 3, 0, 0, 255, 4, 0, 0, 255, 5, 0, 0, 255, 6, 0, 0, 255})
	d := &Device{panelW: 2, panelH: 3, line: 8, pages: 1, shift: [4]uint{0, 8, 16, 24}, canvas: canvas}
	out := make([]byte, 24)
	want := []byte{3, 0, 0, 255, 6, 0, 0, 255, 2, 0, 0, 255, 5, 0, 0, 255, 1, 0, 0, 255, 4, 0, 0, 255}
	d.rotate(canvas, out, 0)
	if !bytes.Equal(out, want) {
		t.Fatalf("canvas: got %v, want %v", out, want)
	}
	ordinary := []byte{4, 0, 0, 255, 1, 0, 0, 255, 5, 0, 0, 255, 2, 0, 0, 255, 6, 0, 0, 255, 3, 0, 0, 255}
	clear(out)
	if err := d.paintFrame(out, 0, ordinary, image.Rectangle{}); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(out, want) {
		t.Fatalf("video: got %v, want %v", out, want)
	}
}
