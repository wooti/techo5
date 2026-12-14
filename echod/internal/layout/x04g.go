//go:build !dot && !spot && !panel

package layout

import (
	"net"
	"os"
)

func init() {
	if Board == "x04g" {
		boardIdme = func(name string) (string, bool) {
			if name != "mac_addr" {
				return "", false
			}
			return x04gFactoryMAC(readX04GMACRecord)
		}
	}
}

// These six-byte records are the factory address and its mirror. Match the
// check in tools/linux/x04g-wifi-bringup.sh so network and API identities agree.
func x04gFactoryMAC(read func(string, int64) ([6]byte, error)) (string, bool) {
	mac, err := read("/dev/mmcblk0p2", 131206)
	if err != nil || mac == [6]byte{} || mac[0]&1 != 0 {
		return "", false
	}
	mirror, err := read("/dev/mmcblk0p20", 208900)
	if err != nil || mac != mirror {
		return "", false
	}
	return net.HardwareAddr(mac[:]).String(), true
}

func readX04GMACRecord(path string, offset int64) (mac [6]byte, err error) {
	f, err := os.Open(path)
	if err != nil {
		return mac, err
	}
	defer f.Close()
	_, err = f.ReadAt(mac[:], offset)
	return mac, err
}
