//go:build !dot && !spot && !panel

package ble

import (
	"testing"

	"github.com/HuskerMinion/techo5/echod/internal/layout"
)

func TestDefaultScannerOnTheMiClockIsTheRawRadio(t *testing.T) {
	was := layout.Board
	t.Cleanup(func() { layout.Board = was })
	layout.Board = "x04g"
	if _, ok := Default().(*Radio); !ok {
		t.Errorf("Default() is %T, want the raw HCI radio", Default())
	}
	layout.Board = "cronos"
	if _, ok := Default().(*bluezScanner); !ok {
		t.Errorf("Default() is %T on another board, want BlueZ's scanner", Default())
	}
}
