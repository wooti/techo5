//go:build !dot

package ambient

import (
	"fmt"
	"log/slog"
	"os"
)

// The Xiaomi Mi Smart Clock's EM3071X sits behind the stock kernel's als_ps driver, which has no
// input or IIO node and no i2c-dev to read it over. Its platform driver's als attribute returns the
// raw ALS count when read, sampled by the driver (about 500 in a lit room on a unit read 2026-12-14).
// The lux a count is worth is not calibrated against a reference, so the count is reported as it
// is: auto-brightness curves for this board work in counts.
const (
	x04gActive = "/sys/class/sensor/m_als_misc/alsactive"
	x04gALS    = "/sys/bus/platform/drivers/als_ps/als"
)

type x04gALSReader struct{}

func (x04gALSReader) sample() (float64, bool, error) {
	v, err := readFloat(x04gALS)
	if err != nil {
		return 0, false, err
	}
	return v, true, nil
}

func (x04gALSReader) close() error {
	return os.WriteFile(x04gActive, []byte("0"), 0o644)
}

func (s *Sensor) startX04G() error {
	if err := os.WriteFile(x04gActive, []byte("1"), 0o644); err != nil {
		return fmt.Errorf("ambient: enabling the sensor: %w", err)
	}
	r := x04gALSReader{}
	v, _, err := r.sample()
	if err != nil {
		return fmt.Errorf("ambient: %w", err)
	}
	s.mu.Lock()
	s.poll = r
	s.mu.Unlock()
	slog.Info("light sensor on", "device", x04gALS, "period", period, "counts", v)
	return nil
}
