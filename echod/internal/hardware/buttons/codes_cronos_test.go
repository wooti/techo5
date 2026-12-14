//go:build !dot && !spot && !panel

package buttons

import "testing"

// The mute button is KEY_POWER under Amazon's kernels and KEY_MICMUTE on the 2nd gen Show 8's
// mainline kernel; both are the mute, and neither is anything else.
func TestShowMuteCodes(t *testing.T) {
	codes := screenButtonCodes("cronos")
	for code, want := range map[uint16]Name{114: VolumeDown, 115: VolumeUp, 116: Mute, 248: Mute} {
		if got, ok := codes[code]; !ok || got != want {
			t.Errorf("code %d is %q (%v), want %q", code, got, ok, want)
		}
	}
	if len(codes) != 4 {
		t.Errorf("%d codes, want 4: %v", len(codes), codes)
	}
}

// Devices that declare the mute's code but are not the mute button: the FocalTech touchscreen's
// gestures, the 2nd gen Show 8's PMIC power key on mainline and the Skylight's RK809 power key. Real
// button devices, such as gpio-keys and gpio-privacy-button, are read.
func TestShowNotButtons(t *testing.T) {
	notButtons := screenNotButtons("cronos")
	for name, want := range map[string]bool{
		"fts_ts": true, "mtk-pmic-keys": true, "rk805 pwrkey": true,
		"gpio-keys": false, "gpio-privacy-button": false, "goodix-ts": false, "adc-keys": false,
	} {
		if notButtons[name] != want {
			t.Errorf("notButtons[%q] = %v, want %v", name, notButtons[name], want)
		}
	}
}

func TestX04GButtons(t *testing.T) {
	codes := screenButtonCodes("x04g")
	if _, ok := codes[116]; ok || codes[248] != Mute || codes[114] != VolumeDown || codes[115] != VolumeUp {
		t.Fatalf("unexpected X04G codes: %v", codes)
	}
	devices := screenNotButtons("x04g")
	if devices["mtk-pmic-keys"] || !devices["mtk-tpd"] {
		t.Fatalf("unexpected X04G input filters: %v", devices)
	}
}

// No Show has a power key of its own: 116 is the mute there, so Has(Power) is false and Home Assistant
// is not offered one.
func TestNoShowHasAPowerKey(t *testing.T) {
	if Has(Power) {
		t.Error("a Show reports a power key")
	}
}
