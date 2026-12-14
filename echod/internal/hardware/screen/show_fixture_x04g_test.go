//go:build x04g && !dot && !spot && !panel

package screen

import (
	"testing"

	"github.com/HuskerMinion/techo5/echod/internal/layout"
)

func showScreenFixture(t *testing.T) {
	t.Helper()
	board, turned := layout.Board, halfTurn
	layout.Board, halfTurn = "cronos", false
	t.Cleanup(func() { layout.Board, halfTurn = board, turned })
}
