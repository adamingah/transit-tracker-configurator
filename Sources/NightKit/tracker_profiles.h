#pragma once
// Route profiles that take over on a schedule. Plain C++ with no ESPHome dependencies, so the
// tracker and the desktop configurator agree on which one is active.
//
// A profile's setting is "name;days;start;end": days are digits from 0 (Sunday) to 6 (Saturday),
// start and end are minutes after midnight. An end at or before the start runs past midnight and
// belongs to the day it started on.

#include <cstdlib>
#include <string>

namespace tracker_profiles {

inline std::string field(const std::string &text, int index) {
  size_t from = 0;
  for (; index > 0; index--) {
    from = text.find(';', from);
    if (from == std::string::npos)
      return "";
    from++;
  }
  return text.substr(from, text.find(';', from) - from);
}

// `day` is 0 for Sunday, `minute` is minutes after midnight, both local time.
inline bool is_active(const std::string &setting, int day, int minute) {
  const std::string days = field(setting, 1), start_text = field(setting, 2), end_text = field(setting, 3);
  if (days.empty() || start_text.empty() || end_text.empty())
    return false;
  const int start = std::atoi(start_text.c_str()), end = std::atoi(end_text.c_str());
  auto on = [&days](int d) { return days.find(char('0' + (d + 7) % 7)) != std::string::npos; };
  if (start < end)
    return on(day) && minute >= start && minute < end;
  return (on(day) && minute >= start) || (on(day - 1) && minute < end);
}

}  // namespace tracker_profiles
