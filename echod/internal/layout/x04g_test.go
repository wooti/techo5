//go:build !dot && !spot && !panel

package layout

import (
	"errors"
	"testing"
)

func TestX04GFactoryMACChecksBothRecords(t *testing.T) {
	addr := [6]byte{0x02, 0x24, 0x82, 0x10, 0x20, 0x30}
	for _, tt := range []struct {
		name    string
		primary [6]byte
		mirror  [6]byte
		err     error
		ok      bool
	}{
		{"matching", addr, addr, nil, true},
		{"different", addr, [6]byte{0x02, 1}, nil, false},
		{"missing", addr, addr, errors.New("missing mirror"), false},
		{"zero", [6]byte{}, [6]byte{}, nil, false},
		{"blank primary", [6]byte{}, addr, nil, true},
		{"blank primary, missing mirror", [6]byte{}, addr, errors.New("missing mirror"), false},
		{"blank primary, multicast mirror", [6]byte{}, [6]byte{0x01, 2}, nil, false},
		{"blank mirror", addr, [6]byte{}, nil, false},
		{"multicast", [6]byte{0x01, 2}, [6]byte{0x01, 2}, nil, false},
	} {
		t.Run(tt.name, func(t *testing.T) {
			got, ok := x04gFactoryMAC(func(path string, off int64) ([6]byte, error) {
				switch {
				case path == "/dev/mmcblk0p2" && off == 131206:
					return tt.primary, nil
				case path == "/dev/mmcblk0p20" && off == 208900:
					return tt.mirror, tt.err
				default:
					t.Fatalf("unexpected factory address location: %s at %d", path, off)
					return [6]byte{}, nil
				}
			})
			if ok != tt.ok || (ok && got != "02:24:82:10:20:30") || (!ok && got != "") {
				t.Fatalf("got %q, %v", got, ok)
			}
		})
	}
}
