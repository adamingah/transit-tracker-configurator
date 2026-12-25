#pragma once
// Decides whether the display should be dimmed. Plain C++ with no ESPHome dependencies, shared with
// the desktop configurator. The sun's position is worked out here, so no internet service is needed.

#include <cmath>
#include <cstdint>

namespace night_dimming {

enum Mode { FIXED_TIMES, SUNSET_TO_SUNRISE, NEVER };

// Height of the sun above the horizon in degrees, good to about 0.01 (US Naval Observatory's
// low-precision formula). Latitude is positive north, longitude positive east.
inline double sun_elevation(int64_t unix_time, double latitude, double longitude) {
  constexpr double RAD = 3.14159265358979 / 180;
  const double days = unix_time / 86400.0 - 10957.5;  // since noon on 2000-01-01
  const double anomaly = std::fmod(357.529 + 0.98560028 * days, 360) * RAD;
  const double sun = (std::fmod(280.459 + 0.98564736 * days, 360) + 1.915 * std::sin(anomaly) + 0.020 * std::sin(2 * anomaly)) * RAD;
  const double tilt = (23.439 - 0.00000036 * days) * RAD;
  const double ascension = std::atan2(std::cos(tilt) * std::sin(sun), std::cos(sun));
  const double declination = std::asin(std::sin(tilt) * std::sin(sun));
  const double sidereal = std::fmod(18.697374558 + 24.06570982441908 * days, 24) * 15 * RAD;
  const double hour_angle = sidereal + longitude * RAD - ascension;
  return std::asin(std::sin(latitude * RAD) * std::sin(declination) +
                   std::cos(latitude * RAD) * std::cos(declination) * std::cos(hour_angle)) / RAD;
}

// Sunrise and sunset are when the top edge of the sun touches the horizon, including refraction.
inline bool sun_is_down(int64_t unix_time, double latitude, double longitude) {
  return sun_elevation(unix_time, latitude, longitude) < -0.833;
}

// Times are minutes after local midnight, and the dim period may run past midnight.
inline bool should_dim(Mode mode, int minute_now, int dim_at, int brighten_at, int64_t unix_time, double latitude, double longitude) {
  switch (mode) {
    case SUNSET_TO_SUNRISE: return sun_is_down(unix_time, latitude, longitude);
    case NEVER: return false;
    default:
      return dim_at < brighten_at ? minute_now >= dim_at && minute_now < brighten_at
                                  : dim_at != brighten_at && (minute_now >= dim_at || minute_now < brighten_at);
  }
}

}  // namespace night_dimming
