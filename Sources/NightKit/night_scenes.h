#pragma once
// Animated night scenes for a 128x32 LED panel. Plain C++ with no ESPHome dependencies, so the
// tracker and the desktop configurator draw exactly the same pixels.
//
// Each scene is composed one row at a time, which keeps memory use to a single row.

#include <algorithm>
#include <cmath>
#include <cstdint>

namespace night_scenes {

static constexpr int W = 128, H = 32;
enum Scene { CLEAR_SKY, RAINY_WINDOW, CITY_TRAIN, DRIFTING_CLOUDS, MOUNTAIN_LAKE, SNOWY_CABIN,
             SEATTLE_SKYLINE, NEON_CITY, MARKET_STREET,
             HOLIDAY_LIGHTS, FIREWORKS, HALLOWEEN, SCENE_COUNT };  // add new ones at the end: trackers save the position
static const char *const SCENE_NAMES[SCENE_COUNT] = {"Clear sky",       "Rainy window",  "City train",
                                                     "Drifting clouds", "Mountain lake", "Snowy cabin",
                                                     "Seattle skyline", "Neon city",     "Market street",
                                                     "Holiday lights",  "Fireworks",     "Halloween"};
static constexpr int SHUFFLE_COUNT = HOLIDAY_LIGHTS;  // the holiday scenes stay out of the nightly shuffle
enum Weather { DRY, RAIN, SNOW };

// ---- Small helpers ----

inline float clamp01(float v) { return std::clamp(v, 0.0f, 1.0f); }
inline float dist(float dx, float dy) { return std::sqrt(dx * dx + dy * dy); }  // much faster than hypot on the ESP32

inline uint32_t hash(uint32_t a, uint32_t b = 0) {
  uint32_t h = a * 0x9E3779B1u ^ (b + 0x7F4A7C15u) * 0x85EBCA77u;
  h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
  h = (h ^ (h >> 12)) * 0x297A2D39u;
  return h ^ (h >> 15);
}
inline int pick(uint32_t h, int lo, int hi) { return lo + int(h % uint32_t(hi - lo + 1)); }

// Position within a repeating cycle, 0..1. Integer modulo keeps it smooth after days of uptime.
inline float cycle(uint32_t ms, uint32_t period, uint32_t offset = 0) {
  return float((ms % period + offset % period) % period) / float(period);
}
inline float wave(uint32_t ms, uint32_t period, uint32_t offset = 0) {
  return std::sin(cycle(ms, period, offset) * 6.2831853f);
}

struct Color {
  float r, g, b;
  Color operator*(float k) const { return {r * k, g * k, b * k}; }
};
inline Color blend(Color a, Color b, float t) {
  return {a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t};
}

struct Row {
  int y;
  Color px[W];
  void fill(Color c) { std::fill(px, px + W, c); }
  void mix(int x, Color c, float a = 1.0f) {
    if (x >= 0 && x < W && a > 0)
      px[x] = blend(px[x], c, clamp01(a));
  }
  void add(int x, Color c, float a = 1.0f) {
    if (x >= 0 && x < W && a > 0)
      px[x] = {px[x].r + c.r * a, px[x].g + c.g * a, px[x].b + c.b * a};
  }
  void span(int x0, int x1, Color c, float a = 1.0f) {
    for (int x = std::max(x0, 0); x <= std::min(x1, W - 1); x++)
      mix(x, c, a);
  }
  void disc(float cx, float cy, float r, Color c, float a) {
    float dy = y - cy;
    if (std::fabs(dy) > r + 1)
      return;
    for (int x = int(cx - r - 1); x <= int(cx + r + 1); x++)
      mix(x, c, a * clamp01(r - dist(x - cx, dy) + 0.5f));
  }
};

// ---- Moon ----

// 0 = new, 0.25 = first quarter, 0.5 = full, 0.75 = last quarter. Counts average lunar months
// from the new moon of 2000-01-06 18:14 UTC, which stays within about half a day of the real phase.
inline float moon_phase(int64_t unix_time) {
  double months = double(unix_time - 947182440LL) / (29.530588853 * 86400.0);
  return float(months - std::floor(months));
}

// Lit from the right while waxing and from the left while waning, as seen from the northern hemisphere.
inline void moon(Row &row, float cx, float cy, float r, float phase, float glow = 1.0f) {
  static const float SEAS[][3] = {{-0.35f, -0.35f, 0.34f}, {0.22f, -0.42f, 0.24f}, {0.42f, -0.02f, 0.2f}, {-0.45f, 0.2f, 0.26f}, {0.05f, 0.5f, 0.16f}};
  const Color light{255, 214, 130};
  const float halo = 9.0f, dy = row.y - cy;
  if (std::fabs(dy) > r + halo)
    return;
  const float terminator = std::cos(phase * 6.2831853f), illumination = (1 - terminator) / 2;
  const float half = std::sqrt(std::max(r * r - dy * dy, 0.0f));
  for (int x = int(cx - r - halo); x <= int(cx + r + halo); x++) {
    float dx = x - cx, d = dist(dx, dy);
    float far = clamp01(1 - (d - r) / halo);
    if (d > r)
      row.add(x, light, 0.16f * glow * illumination * far * far);
    float disc = clamp01(r - d + 0.5f);
    if (disc <= 0)
      continue;
    float lit = phase < 0.5f ? clamp01(dx - terminator * half + 0.5f) : clamp01(-terminator * half - dx + 0.5f);
    float shade = 1;
    if (r > 7)
      for (auto &s : SEAS)
        shade -= 0.3f * clamp01((s[2] * r - dist(dx - s[0] * r, dy - s[1] * r)) * 0.6f + 0.3f);
    row.mix(x, blend(Color{26, 26, 34}, light * shade, lit), disc);
  }
}

// ---- Stars ----

struct Star {
  uint8_t x, y;
  uint16_t period_ms, phase_ms;
  bool big;  // draws a small "+" sparkle at its brightest
};
static const Star STARS[] = {
    {4, 6, 3100, 0, false},      {11, 22, 4300, 900, false},  {17, 11, 5200, 2100, true},   {24, 27, 3700, 1500, false},
    {29, 4, 4700, 3300, false},  {36, 17, 3300, 700, false},  {43, 8, 5900, 4100, false},   {47, 25, 4900, 2600, true},
    {55, 13, 3500, 1900, false}, {60, 3, 4100, 300, false},   {66, 20, 5300, 3700, false},  {71, 29, 3900, 1100, false},
    {75, 8, 6100, 5000, true},   {82, 17, 3200, 2400, false}, {87, 26, 4500, 600, false},   {90, 4, 3800, 2900, false},
    {120, 5, 4400, 1700, false}, {123, 19, 3600, 200, false}, {116, 28, 5100, 3000, false},
};
inline void stars(Row &row, uint32_t ms, int below = H, float strength = 1.0f) {
  const Color c{215, 225, 255};
  for (const Star &s : STARS) {
    if (s.y >= below || std::abs(s.y - row.y) > 1)
      continue;
    float w = 0.5f - 0.5f * std::cos(cycle(ms, s.period_ms, s.phase_ms) * 6.2831853f);
    float level = (0.2f + 0.8f * w * w) * strength;
    if (s.y == row.y)
      row.mix(s.x, c, level);
    if (s.big && level > 0.6f) {
      float arm = (level - 0.6f) * 1.2f;
      if (s.y == row.y) {
        row.mix(s.x - 1, c, arm);
        row.mix(s.x + 1, c, arm);
      } else {
        row.mix(s.x, c, arm);
      }
    }
  }
}

// ---- Scenes ----

inline void clear_sky(Row &row, uint32_t ms, float phase) {
  row.fill({0, 0, 0});
  stars(row, ms);
  // A shooting star every 23 seconds, from a different place each time.
  uint32_t t = ms % 23000;
  if (t < 900) {
    uint32_t h = hash(ms / 23000, 5);
    float head = t * 0.045f;
    for (int i = 0; i < 12; i++) {
      float p = head - i;
      if (p >= 0 && int(pick(h >> 8, 1, 12) + p * 0.35f) == row.y)
        row.mix(int(pick(h, 4, 55) + p), {235, 240, 255}, (1 - i / 12.0f) * clamp01((900 - int(t)) / 300.0f));
    }
  }
  moon(row, 103.5f, 15.5f, 10.5f, phase, 0.6f);
}

inline void rainy_window(Row &row, uint32_t ms, float) {
  const int y = row.y;
  row.fill(blend({14, 18, 40}, {30, 24, 44}, y / 28.0f));
  // Blurred city lights outside
  static const struct { uint8_t x, y, r; Color c; } LIGHTS[] = {
      {10, 18, 5, {255, 150, 60}}, {23, 9, 4, {60, 190, 200}},  {34, 21, 4, {255, 90, 90}},  {47, 14, 5, {255, 190, 90}}, {58, 23, 3, {90, 150, 255}},
      {73, 11, 4, {255, 120, 170}}, {82, 20, 4, {120, 130, 255}}, {98, 7, 4, {80, 200, 170}}, {110, 22, 4, {255, 200, 110}}, {120, 13, 4, {200, 110, 255}},
  };
  uint32_t n = 0;
  for (auto &l : LIGHTS)
    row.disc(l.x, l.y, l.r, l.c, 0.30f + 0.07f * wave(ms, 7000 + 900 * n, 1700 * n)), n++;
  // Quick streaks, then slow drops that crawl down the glass
  const Color water{170, 200, 240};
  for (uint32_t i = 0; i < 26; i++) {
    uint32_t period = 900 + hash(i) % 900, shifted = ms + hash(i, 1) % period;
    int x = pick(hash(i, 2 + shifted / period), 0, W - 1), len = 3 + i % 3;
    int back = int(cycle(shifted, period) * (H + 8)) - 4 - y;
    if (back >= 0 && back < len)
      row.mix(x, water, 0.42f * (1 - float(back) / len));
  }
  for (uint32_t i = 0; i < 9; i++) {
    uint32_t period = 9000 + hash(i, 3) % 7000, shifted = ms + hash(i, 4) % period;
    float p = cycle(shifted, period);
    int x = pick(hash(i, 5 + shifted / period), 3, W - 4);
    int back = int((p + 0.02f * std::sin(p * 60)) * (H + 8)) - 4 - y;
    if (back >= 0 && back < 9)
      row.mix(x, water, back < 2 ? 0.8f : 0.24f * (1 - back / 9.0f));
  }
  // Window frame and sill
  const Color wood{74, 44, 28};
  if (y == 0)
    row.fill(wood * 0.7f);
  for (int x : {0, 63, 64, 127})
    row.mix(x, wood * 0.7f);
  if (y >= 28)
    row.fill(wood * (y == 28 ? 1.35f : 0.8f));
  // A mug with steam
  if (y >= 23 && y <= 27) {
    row.span(14, 19, {150, 170, 175});
    if (y == 24 || y == 26)
      row.mix(20, {150, 170, 175});
    if (y == 25)
      row.mix(21, {150, 170, 175});
  }
  if (y >= 14 && y <= 22)
    for (int k = 0; k < 2; k++)
      row.mix(int(std::lround(15.5f + 2 * k + 1.2f * std::sin(y * 0.8f + k * 2 + cycle(ms, 4200) * 6.2831853f))), {220, 220, 230}, 0.34f * (y - 13) / 9.0f);
  // A cat watching the rain, tail swishing
  static const char *const CAT[] = {".X...X...", ".XX.XX...", ".XXXXX...", ".XXXXX...", ".XXXXX...", "..XXXXX..", ".XXXXXXX.", ".XXXXXXXX", ".XXXXXXXX", ".XXXXXXXX", ".XXXXXXXX"};
  const Color fur{214, 122, 52};
  if (y >= 17 && y <= 27) {
    const char *line = CAT[y - 17];
    bool twitch = y == 17 && ms % 6100 < 160;
    for (int x = 0; x < 9; x++)
      if (line[x] == 'X' && !(twitch && x == 5))
        row.mix(92 + x, fur * (y > 20 && (y & 1) ? 0.72f : 1.0f));
  }
  for (int i = 0; i < 8; i++) {
    float lift = i * i * 0.05f * (1 + wave(ms, 3400));
    if (int(std::lround(27 - lift)) == y)
      row.mix(101 + i, fur * 0.85f);
  }
}

inline void city_train(Row &row, uint32_t ms, float phase) {
  const int y = row.y;
  row.fill(blend({18, 14, 52}, {86, 38, 78}, clamp01(y / 24.0f)));
  stars(row, ms, 12, 0.7f);
  moon(row, 106, 7.5f, 5, phase);
  // Two rows of buildings, with windows that switch on and off through the night
  for (uint32_t layer = 0; layer < 2; layer++) {
    int x = layer ? -3 : 0;
    for (uint32_t b = 0; x < W; b++) {
      uint32_t h = hash(b, 40 + layer);
      int width = pick(h, 7, 13), top = layer ? pick(h >> 8, 13, 21) : pick(h >> 8, 6, 14);
      if (!layer && x > 92 && x < 114)
        top = std::max(top, 14);  // keep the moon in view
      if (y >= top) {
        row.span(x, x + width - 1, layer ? Color{10, 9, 24} : Color{30, 22, 58});
        if (y > top && (y - top) % 2 == 1)
          for (int wx = x + 1; wx < x + width - 1; wx += 2) {
            uint32_t cell = hash(wx * 64 + y, 50 + layer), lit = hash(cell, (ms / 1000 + cell % 40) / 40);
            if (lit % 100 < (layer ? 34 : 20))
              row.mix(wx, cell % 7 == 0 ? Color{130, 190, 230} : Color{255, 184, 92}, layer ? 0.62f : 0.34f);
          }
      }
      x += width + (layer ? pick(h >> 16, 0, 3) : 0);
    }
  }
  // Elevated track
  if (y >= 27)
    row.fill({14, 12, 26});
  if (y == 27)
    row.fill({78, 74, 98});
  if (y > 27)
    for (int x = 7; x < W; x += 20)
      row.span(x, x + 1, {54, 50, 72});
  // A train every 20 seconds, alternating directions
  uint32_t t = ms % 20000;
  if (t < 9000 && y >= 21 && y <= 26) {
    const int length = 58;
    bool right = (ms / 20000) % 2 == 0;
    int travel = int(t * (W + length + 24) / 9000) - length - 12, nose = right ? travel + length : W - travel - length;
    for (int i = 0; i < length; i++) {
      int car = i % 15, x = right ? nose - i : nose + i;
      if (car == 14) {
        if (y == 25)
          row.mix(x, {60, 62, 74});
        continue;
      }
      if (y == 21 && (i == 0 || i == length - 1))
        continue;
      Color c = y == 21 ? Color{120, 126, 140} : y == 25 ? Color{0, 124, 173} : y == 26 ? Color{44, 46, 58} : Color{176, 184, 196};
      if ((y == 22 || y == 23) && car != 0 && car != 13 && car % 4 != 0)
        c = {255, 222, 150};
      row.mix(x, c);
    }
    if (y == 24 || y == 25)
      for (int i = 1; i <= 11; i++)
        row.add(right ? nose + i : nose - i, {255, 236, 190}, 0.5f * (1 - i / 12.0f));
  }
}

inline void drifting_clouds(Row &row, uint32_t ms, float phase) {
  const int y = row.y;
  row.fill(blend({12, 16, 50}, {34, 48, 96}, y / 31.0f));
  stars(row, ms, 26, 0.85f);
  moon(row, 84, 14.5f, 9.5f, phase, 1.3f);
  static const float PUFFS[][3] = {{0, 1, 4.2f}, {6, -1.5f, 5.4f}, {13, -0.5f, 4.8f}, {19, 1.5f, 3.6f}, {-6, 2.2f, 2.8f}, {25, 2.6f, 2.4f}};
  static const struct { int8_t y; uint8_t offset, seconds; float size, alpha; Color c; } CLOUDS[] = {
      {8, 20, 150, 0.7f, 0.55f, {74, 88, 140}},    {20, 120, 130, 0.8f, 0.6f, {70, 84, 136}}, {14, 75, 140, 0.75f, 0.55f, {80, 94, 146}},
      {25, 10, 85, 1.1f, 0.85f, {104, 116, 168}},  {28, 95, 80, 1.25f, 0.9f, {112, 124, 176}}, {4, 150, 95, 0.9f, 0.75f, {92, 106, 160}},
  };
  const float illumination = (1 - std::cos(phase * 6.2831853f)) / 2;
  for (auto &c : CLOUDS) {
    float x = std::fmod(c.offset + cycle(ms, c.seconds * 1000u) * 200.0f, 200.0f) - 36;
    if (y < c.y - 8 * c.size || y > c.y + 3 * c.size)
      continue;  // the bottoms are flat
    // Find how much of this cloud covers each pixel before blending, so overlapping puffs stay flat.
    for (int px = std::max(0, int(x - 12 * c.size)); px <= std::min(W - 1, int(x + 30 * c.size)); px++) {
      float cover = 0;
      for (auto &p : PUFFS)
        cover = std::max(cover, clamp01((p[2] * c.size - dist(px - x - p[0] * c.size, y - c.y - p[1] * c.size)) * 0.5f + 0.3f));
      if (cover > 0) {
        float near = clamp01(1 - dist(px - 84.0f, y - 14.5f) / 34) * illumination;
        float top = clamp01((c.y - y) * 0.09f + 0.3f);
        row.mix(px, blend(c.c, {236, 220, 190}, near * (0.25f + 0.5f * top)), cover * c.alpha);
      }
    }
  }
}

inline Color lake_sky(int y) { return blend({16, 18, 60}, {74, 54, 112}, clamp01(y / 20.0f)); }
inline int peak_top(int x) {
  // A broad volcano with a rounded summit and rough flanks
  float d = std::fabs(x - 84.0f);
  float rise = 16.5f - (d < 4 ? d * 0.15f : 0.6f + (d - 4) * 0.44f) + (hash(x / 2, 60) % 100) * 0.011f;
  return 20 - int(rise);
}
inline Color peak_color(int x, int y) {
  int depth = y - peak_top(x);
  bool snow = y < 11 + int(hash(x, 61) % 4) - (depth < 1 ? 0 : 1);
  float side = x < 84 ? 1.0f : 0.55f;  // the moon is on the left
  return snow ? Color{186, 192, 226} * side : Color{44, 44, 92} * (0.45f + 0.4f * side);
}
inline void mountain_lake(Row &row, uint32_t ms, float phase) {
  const int y = row.y, shore = 20;
  if (y <= shore) {
    row.fill(lake_sky(y));
    stars(row, ms, 14, 0.8f);
    moon(row, 27, 7.5f, 5.5f, phase);
    for (int x = 0; x < W; x++) {
      if (y >= peak_top(x))
        row.mix(x, peak_color(x, y));
      if (y >= shore - 2 - int(hash(x / 2, 62) % 3) + (x & 1))
        row.mix(x, {12, 34, 34});
    }
  } else {
    // The lake mirrors the scene above, broken up by slow ripples
    const int mirror = shore - int((y - shore) * 1.7f);
    const float ripple = wave(ms, 5200, y * 900) * (0.6f + (y - shore) * 0.16f);
    for (int x = 0; x < W; x++) {
      int sx = std::clamp(int(std::lround(x + ripple)), 0, W - 1);
      Color c = mirror >= peak_top(sx) ? peak_color(sx, mirror) : lake_sky(mirror);
      if (mirror >= shore - 2)
        c = {12, 34, 34};
      row.px[x] = c * 0.55f;
    }
    const float light = 0.25f + 0.75f * (1 - std::cos(phase * 6.2831853f)) / 2;
    const int spread = 2 + (y - shore) / 2;
    for (int x = 27 - spread; x <= 27 + spread; x++) {
      uint32_t h = hash(x * 40 + y, 63);
      float glint = wave(ms, 1800 + h % 1700, h >> 8);
      if (glint > 0)
        row.mix(x, {255, 220, 150}, glint * light * (1 - std::fabs(x - 27.0f) / (spread + 1)));
    }
  }
  // A ferry crossing with its lights on
  float p = cycle(ms, 90000);
  int fx = int(p * (W + 30)) - 18;
  if (y == 19)
    row.span(fx + 5, fx + 9, {190, 196, 206});
  if (y == 20)
    for (int i = 1; i < 14; i++)
      row.mix(fx + i, i % 2 ? Color{255, 214, 130} : Color{170, 178, 190});
  if (y == 21)
    row.span(fx, fx + 14, {28, 96, 74});
  if (y == 22 || y == 23)
    for (int i = 1; i < 14; i += 2)
      row.mix(fx + i + (wave(ms, 1500, y * 400) > 0), {255, 200, 110}, y == 22 ? 0.4f : 0.2f);
}

inline int snow_ground(int x) { return 26 - int(std::lround(1.6f * std::sin(x * 0.055f + 0.6f) + 0.8f * std::sin(x * 0.13f))); }
inline void snowy_cabin(Row &row, uint32_t ms, float phase) {
  const int y = row.y;
  row.fill(blend({14, 20, 56}, {52, 58, 104}, y / 28.0f));
  stars(row, ms, 12, 0.6f);
  moon(row, 101, 8, 5.5f, phase);
  // Pines
  static const uint8_t PINES[][2] = {{6, 15}, {17, 11}, {27, 16}, {72, 12}, {81, 17}, {90, 14}, {113, 13}, {122, 17}};
  for (auto &p : PINES) {
    int base = snow_ground(p[0]), height = p[1], up = base - y;
    if (up < 0 || up > height)
      continue;
    if (up < 2) {
      row.mix(p[0], {58, 38, 30});
      continue;
    }
    int tier = (height - up) % 4, half = (height - up) / 4 + tier / 2 + (tier == 3);
    row.span(p[0] - half, p[0] + half, {16, 62, 52});
    if (tier == 3 || up == height)
      row.span(p[0] - half, p[0] - half + std::max(0, half - 1), {150, 164, 200});
  }
  // Smoke
  if (y < 13)
    for (int k = 0; k < 2; k++) {
      float drift = (12 - y) * 0.55f + 1.4f * std::sin(y * 0.55f - cycle(ms, 6000) * 6.2831853f + k);
      row.mix(int(std::lround(57 + drift)) + k, {150, 154, 182}, 0.5f * clamp01((y + 1) / 10.0f));
    }
  // Cabin
  if (y >= 13 && y <= 16)
    row.span(56, 58, {92, 60, 52});
  if (y >= 14 && y <= 18) {
    int half = 4 + (y - 14) * 2;
    row.span(50 - half, 50 + half, y == 18 ? Color{120, 132, 172} : Color{196, 206, 232});
  }
  if (y >= 19 && y <= 26) {
    row.span(42, 58, y % 2 ? Color{98, 56, 34} : Color{78, 44, 28});
    float flicker = 0.9f + 0.06f * wave(ms, 730) + 0.04f * wave(ms, 410);
    if (y >= 21 && y <= 23)
      for (int x : {45, 46, 47})
        row.mix(x, Color{255, 186, 84} * (x == 46 || y == 22 ? flicker * 0.8f : flicker));
    if (y >= 21)
      row.span(52, 54, y == 23 ? Color{180, 130, 60} : Color{52, 30, 22});
  }
  // Snow on the ground, warmed by the window
  for (int x = 0; x < W; x++) {
    int top = snow_ground(x);
    if (y >= top) {
      row.px[x] = blend({148, 162, 206}, {74, 84, 134}, clamp01((y - top) / 6.0f));
      row.mix(x, {255, 186, 100}, 0.4f * clamp01(1 - dist(x - 46.0f, (y - 27.0f) * 2) / 9));
    }
  }
  // Falling snow
  for (uint32_t i = 0; i < 34; i++) {
    uint32_t period = 6000 + hash(i, 70) % 6000, shifted = ms + hash(i, 71) % period;
    int fy = int(cycle(shifted, period) * (H + 2)) - 1;
    if (fy == y)
      row.mix(int(std::lround(pick(hash(i, 72 + shifted / period), 0, W - 1) + 2.2f * wave(ms, 3000 + i * 90, i * 500))), {235, 240, 255}, i % 3 ? 0.5f : 0.95f);
  }
}

// ---- Scrolling cities ----

// Where something at `x` in a looping world appears on screen. Allows for things up to 80 pixels wide.
inline int place(int x, int scroll, int world) {
  int s = (x - scroll) % world;
  if (s < 0)
    s += world;
  return s > world - 80 ? s - world : s;
}

// Tiny 3x5 lettering for signs. Each row is three bits; M is drawn five wide.
inline void sign(Row &row, int x, int y, const char *text, Color c, float a = 1.0f) {
  static const struct { char ch; uint8_t rows[5]; } LETTERS[] = {
      {'A', {2, 5, 7, 5, 5}}, {'B', {6, 5, 6, 5, 6}}, {'C', {3, 4, 4, 4, 3}}, {'D', {6, 5, 5, 5, 6}}, {'E', {7, 4, 6, 4, 7}}, {'I', {7, 2, 2, 2, 7}}, {'K', {5, 5, 6, 5, 5}},
      {'L', {4, 4, 4, 4, 7}}, {'N', {6, 5, 5, 5, 5}}, {'O', {7, 5, 5, 5, 7}}, {'P', {6, 5, 6, 4, 4}}, {'R', {6, 5, 6, 5, 5}}, {'T', {7, 2, 2, 2, 2}}, {'U', {5, 5, 5, 5, 7}},
  };
  static const uint8_t WIDE_M[5] = {17, 27, 21, 17, 17};
  const int line = row.y - y;
  if (line < 0 || line > 4)
    return;
  for (; *text; text++) {
    int width = *text == 'M' ? 5 : 3, bits = *text == 'M' ? WIDE_M[line] : 0;
    for (auto &l : LETTERS)
      if (l.ch == *text)
        bits = l.rows[line];
    for (int i = 0; i < width; i++)
      if (bits >> (width - 1 - i) & 1)
        row.mix(x + i, c, a);
    x += width + 1;
  }
}

// A plain tower with windows that switch on and off through the night.
inline void tower(Row &row, uint32_t ms, int x, int width, int top, int base, Color wall, uint32_t seed, int lit_percent, float glow, int step = 2) {
  const int y = row.y;
  if (y < top || y > base || x >= W || x + width <= 0)
    return;
  row.span(x, x + width - 1, wall);
  if (y > top && y < base && (y - top) % 2 == 1)
    for (int i = 1; i < width - 1; i += step) {
      uint32_t cell = hash(seed * 64 + i, y), lit = hash(cell, (ms / 1000 + cell % 40) / 40);
      if (int(lit % 100) < lit_percent)
        row.mix(x + i, cell % 6 == 0 ? Color{140, 200, 235} : Color{255, 188, 98}, glow);
    }
}

// A looping row of anonymous buildings for the background.
inline void far_towers(Row &row, uint32_t ms, int scroll, int tallest, int shortest, int base, Color wall, uint32_t seed, int lit_percent, float glow) {
  static constexpr int WORLD = 256;
  for (int i = 0; i < 26; i++) {
    uint32_t h = hash(i, seed);
    tower(row, ms, place(i * 10, scroll, WORLD), pick(h, 7, 12), pick(h >> 8, tallest, shortest), base, wall, seed + i, lit_percent, glow);
  }
}

inline void ferris_wheel(Row &row, uint32_t ms, int cx, int cy, float r, Color a, Color b) {
  const float dy = row.y - cy;
  if (cx + r < 0 || cx - r > W || std::fabs(dy) > r + 1)
    return;
  const float turn = cycle(ms, 40000) * 6.2831853f, chase = cycle(ms, 3000) * 6.2831853f;
  for (int x = int(cx - r - 1); x <= int(cx + r + 1); x++) {
    if (x < 0 || x >= W)
      continue;
    float dx = x - cx, d = dist(dx, dy);
    if (d > r + 0.5f)
      continue;
    float angle = std::atan2(dy, dx);
    if (d > r - 0.6f)
      row.mix(x, blend(a, b, 0.5f + 0.5f * std::sin(angle * 2 - chase)), 0.95f);
    else if (d < 1.2f)
      row.mix(x, {255, 255, 255}, 0.8f);
    else if (std::fabs(std::sin((angle - turn) * 4)) * d < 0.55f)
      row.mix(x, blend(a, b, 0.5f), 0.35f);
  }
}

// Seattle from Elliott Bay, drifting past from the Space Needle to the port cranes.
inline void seattle_skyline(Row &row, uint32_t ms, float phase) {
  static constexpr int WORLD = 320, SHORE = 27;
  const int y = row.y, scroll = int(cycle(ms, 80000) * WORLD);
  if (y > SHORE) {
    // Dark water with wobbling streaks of city light
    row.fill(blend({10, 22, 48}, {5, 10, 28}, (y - SHORE) / 4.0f));
    for (int x = 0; x < W; x++) {
      uint32_t h = hash((x + scroll) % WORLD / 2, 90);
      if (h % 100 < 46) {
        float shimmer = 0.5f + 0.5f * wave(ms, 1700 + h % 1500, h >> 9 ^ y * 700);
        row.mix(x, h % 5 == 0 ? Color{70, 190, 200} : h % 5 == 1 ? Color{230, 90, 110} : Color{255, 180, 90}, shimmer * (0.5f - 0.1f * (y - SHORE)));
      }
    }
  } else {
    row.fill(blend({10, 14, 48}, {58, 50, 104}, y / 27.0f));
    stars(row, ms, 13, 0.7f);
    moon(row, 106, 6.5f, 4.5f, phase);
    // Mount Rainier, far away, so it hardly moves
    int peak = place(120, int(cycle(ms, 480000) * WORLD * 2) % (WORLD * 2), WORLD * 2) - 10;
    for (int x = std::max(0, peak - 44); x <= std::min(W - 1, peak + 44); x++) {
      float d = std::fabs(float(x - peak));
      int top = 9 + int((d < 5 ? d * 0.2f : 1 + (d - 5) * 0.42f) + (hash(x - peak + 99, 91) % 100) * 0.01f);
      if (y >= top)
        row.mix(x, y < 15 + int(hash(x - peak + 99, 92) % 4) ? Color{132, 136, 184} * (x < peak ? 0.7f : 1.0f) : Color{42, 42, 88}, 0.9f);
    }
    far_towers(row, ms, scroll * 256 / WORLD % 256, 15, 21, SHORE, {24, 24, 58}, 93, 22, 0.3f);
    if (y >= 23)
      for (int i = 0; i < 32; i++) {  // low waterfront buildings
        uint32_t h = hash(i, 94);
        tower(row, ms, place(i * 10, scroll, WORLD), 10, pick(h, 23, 25), SHORE, {13, 14, 32}, 300 + i, 38, 0.6f);
      }
  }
  auto at = [&](int x) { return place(x, scroll, WORLD); };
  const Color white{214, 220, 232}, dark{16, 17, 38};
  int x = at(24);  // Space Needle
  if (y <= SHORE && x > -10 && x < W + 10) {
    if (y == 1)
      row.mix(x, {255, 60, 50}, 0.35f + 0.65f * (ms % 2000 < 900));
    if (y >= 2 && y <= 5)
      row.mix(x, white, 0.8f);
    if (y == 6)
      row.span(x - 2, x + 2, white);
    if (y == 7)
      row.span(x - 4, x + 4, {255, 214, 130});
    if (y == 8)
      row.span(x - 6, x + 6, white);
    if (y == 9)
      row.span(x - 3, x + 3, {150, 156, 176});
    if (y >= 10) {
      int half = y < 11 ? 2 : y < 20 ? 1 : y < 24 ? 2 : 3;
      row.span(x - half, x + half, {52, 54, 84});
      row.mix(x - half, white);
      row.mix(x + half, white);
      if (y == 21)
        row.span(x - 3, x + 3, {255, 200, 120});
    }
  }
  // Monorail, gliding between the Needle and downtown
  if (y >= 20 && y <= SHORE) {
    int a = at(34), b = a + 60;
    if (y == 23)
      row.span(a, b, {96, 98, 120});
    if (y > 23)
      for (int p = a + 4; p < b; p += 13)
        row.mix(p, {80, 82, 104});
    if (y >= 21 && y <= 22) {
      float t = cycle(ms, 24000);
      int m = a + int((t < 0.5f ? t : 1 - t) * 2 * 44);
      for (int i = 0; i < 16; i++)
        row.mix(m + i, y == 22 ? Color{206, 48, 52} : i % 4 == 0 ? white : Color{255, 224, 150});
    }
  }
  if (y <= SHORE) {
    // Two Union Square, with its curved crown
    x = at(116);
    if (y >= 9)
      tower(row, ms, x + (y < 11 ? 3 - (y - 9) : 0), y < 11 ? 8 + (y - 9) : 11, 9, SHORE, {40, 52, 78}, 400, 45, 0.65f);
    // 1201 Third Avenue: stepped shoulders and a lit rounded top
    x = at(133);
    if (y >= 5) {
      int inset = y == 5 ? 4 : y == 6 ? 3 : y < 10 ? 2 : y < 14 ? 1 : 0;
      tower(row, ms, x + inset, 12 - inset * 2, 5, SHORE, {60, 44, 66}, 401, 45, 0.65f);
      if (y <= 7)
        row.span(x + inset, x + 11 - inset, {120, 214, 190}, 0.75f);
    }
    // Columbia Center: three dark slabs of different heights
    x = at(151);
    tower(row, ms, x, 5, 6, SHORE, dark, 402, 34, 0.7f);
    tower(row, ms, x + 4, 6, 2, SHORE, {20, 21, 46}, 403, 40, 0.7f);
    tower(row, ms, x + 9, 5, 9, SHORE, dark, 404, 34, 0.7f);
    if (y == 1)
      row.mix(x + 6, {255, 60, 50}, 0.35f + 0.65f * (ms % 2600 < 1200));
    // Rainier Tower, balanced on its narrow foot
    x = at(170);
    tower(row, ms, x, 10, 9, 22, {92, 96, 120}, 405, 50, 0.7f);
    if (y > 22) {
      int inset = std::min(y - 22, 3);
      row.span(x + inset, x + 9 - inset, {112, 116, 138});
    }
    // Central Library: tilted glass
    x = at(185);
    if (y >= 18)
      for (int i = 0, shift = y < 21 ? 2 : y < 24 ? 0 : 1; i < 13; i++)
        row.mix(x + shift + i, (i + y) % 3 ? Color{66, 132, 150} : Color{150, 220, 226}, 0.85f);
    // Smith Tower: white, with a pyramid cap and a blue light on top
    x = at(206);
    if (y == 6)
      row.mix(x + 4, {90, 150, 255});
    if (y >= 7 && y < 12)
      row.span(x + 4 - (y - 7) / 2, x + 4 + (y - 7) / 2, {186, 196, 206});
    tower(row, ms, x + 1, 7, 12, 19, {150, 152, 164}, 406, 45, 0.8f);
    tower(row, ms, x - 1, 11, 20, SHORE, {128, 130, 146}, 407, 45, 0.8f);
    // King Street Station clock tower
    x = at(226);
    if (y >= 13 && y < 16)
      row.span(x + 2 - (y - 13), x + 2 + (y - 13), {60, 120, 104});
    if (y >= 16)
      row.span(x, x + 4, {132, 72, 56});
    if (y >= 17 && y <= 19)
      row.span(x + 1, x + 3, {255, 240, 200});
    // The stadium's roof arches
    x = at(240);
    if (y >= 15)
      for (int i = 0; i <= 36; i++) {
        float u = (i - 18) / 18.0f;
        int arch = 16 + int(u * u * 7);
        if (y == arch)
          row.mix(x + i, (i + ms / 400) % 6 < 3 ? Color{105, 230, 90} : Color{90, 170, 255});
        else if (y > arch && (y >= 23 || i % 6 == 0))
          row.mix(x + i, y >= 23 && y % 2 ? Color{84, 110, 150} : Color{44, 52, 84}, 0.9f);
      }
    // Port cranes
    for (int c : {286, 303}) {
      x = at(c);
      const Color orange{230, 104, 44};
      if (y >= 14 && y <= SHORE) {
        row.mix(x + 3, orange);
        row.mix(x + 8, orange);
        if (y == 14)
          row.span(x - 4, x + 12, orange);
        if (y == 20)
          row.span(x + 3, x + 8, orange);
      }
      if (y >= 9 && y < 14) {
        row.mix(x + 3 + (14 - y) / 2, orange);
        row.mix(x + 4 - (y - 9), orange, 0.6f);
      }
    }
  }
  ferris_wheel(row, ms, at(102), 18, 8, {90, 235, 255}, {190, 90, 255});  // the Great Wheel, on its pier
  if (y >= 19 && y <= SHORE) {
    int half = (y - 18) / 2;
    row.mix(at(102) - half, {120, 124, 150});
    row.mix(at(102) + half, {120, 124, 150});
  }
  // A ferry on the bay, faster than the shore
  x = W - int(cycle(ms, 46000) * (W + 60));
  if (y == 26)
    row.span(x + 6, x + 11, white);
  if (y == 27)
    for (int i = 1; i < 17; i++)
      row.mix(x + i, i % 2 ? Color{255, 220, 140} : white);
  if (y == 28)
    row.span(x, x + 17, white);
  if (y == 29)
    row.span(x + 1, x + 16, {24, 110, 84});
  if (y == 30)
    row.span(x + 3, x + 20, {180, 200, 220}, 0.25f);
}

// An imaginary town in purple and pink, scrolling by.
inline void neon_city(Row &row, uint32_t ms, float phase) {
  static constexpr int WORLD = 384, GROUND = 29;
  const int y = row.y, scroll = int(cycle(ms, 76800) * WORLD);
  row.fill(y < 16 ? blend({34, 10, 74}, {92, 26, 128}, y / 16.0f) : blend({92, 26, 128}, {196, 62, 140}, (y - 16) / 13.0f));
  stars(row, ms, 14, 0.7f);
  moon(row, 30, 8, 5.5f, phase);
  far_towers(row, ms, int(cycle(ms, 153600) * 256), 11, 20, GROUND, {104, 34, 134}, 110, 12, 0.35f);
  far_towers(row, ms, int(cycle(ms, 76800) * 256), 15, 24, GROUND, {66, 20, 104}, 140, 24, 0.55f);
  auto at = [&](int x) { return place(x, scroll, WORLD); };
  const Color ink{30, 8, 58}, pink{255, 84, 176}, cyan{70, 230, 240}, gold{255, 196, 92};
  for (int i = 0; i < 38; i++) {  // rooftops
    uint32_t h = hash(i, 170);
    tower(row, ms, place(i * 10, scroll, WORLD), 11, pick(h, 24, 27), GROUND, ink, 500 + i, 30, 0.7f);
  }
  int x = at(8);  // Volcano, glowing and smoking
  if (y >= 10)
    for (int i = -24; i <= 24; i++) {
      int top = std::max(13, 10 + std::abs(i) * 3 / 4);
      if (y >= top && y <= GROUND) {
        bool lava = std::abs(i - int(std::lround(1.5f * std::sin(y * 0.7f)))) <= (y < 17 ? 1 : 0) && y < 24;
        row.mix(x + i, lava ? blend({255, 90, 40}, {255, 200, 90}, 0.5f + 0.5f * wave(ms, 2300, y * 180)) : Color{46, 14, 78});
      }
    }
  if (y < 13)
    for (int k = 0; k < 3; k++)
      row.mix(x + k - 1 + int(std::lround((12 - y) * 0.5f + 1.5f * std::sin(y * 0.6f + cycle(ms, 5000) * 6.2831853f))), {255, 150, 170}, 0.35f * y / 12.0f);
  x = at(52);  // Diner with an arrow sign
  if (y >= 23 && y <= GROUND)
    row.span(x, x + 25, y == 23 ? cyan : y == 25 || y == 26 ? gold : Color{86, 30, 96});
  if (y >= 13 && y <= 21) {
    row.span(x + 2, x + 24, ink);
    if (y == 13 || y == 21)
      row.span(x + 2, x + 24, pink, 0.9f);
    sign(row, x + 4, 15, "DINER", cyan, ms % 7000 < 140 ? 0.25f : 1.0f);
  }
  if (y == 22)
    for (int i : {6, 20})
      row.mix(x + i, ink);
  x = at(92);  // Rocket on its pad, with a blinking tower
  if (y >= 9 && y <= GROUND) {
    int half = y < 11 ? 0 : y < 13 ? 1 : y < 24 ? 2 : y < 27 ? 3 : 0;
    if (y < 27)
      row.span(x - half, x + half, y == 15 || y == 16 ? cyan : y < 12 || y >= 24 ? Color{255, 90, 96} : Color{226, 214, 240});
    if (y >= 11) {
      row.mix(x + 6, {120, 60, 150});
      row.mix(x + 8, {120, 60, 150});
      row.mix(x + 7, {120, 60, 150}, y % 2 ? 1 : 0);
    }
  }
  if (y == 10)
    row.mix(x + 7, {255, 60, 60}, 0.3f + 0.7f * (ms % 1600 < 700));
  // Suspension bridge
  x = at(112);
  if (y >= 11 && y <= GROUND) {
    if (y == 25)
      row.span(x, x + 64, {255, 128, 110});
    for (int i = 0; i <= 64; i++) {
      float u = i < 14 ? (14 - i) / 14.0f : i > 50 ? (i - 50) / 14.0f : 1 - std::fabs(i - 32.0f) / 18.0f;
      int cable = i < 14 || i > 50 ? 12 + int(u * 13) : 23 - int(u > 0 ? (1 - u) * (1 - u) * 11 : 11);
      if (y == cable)
        row.mix(x + i, i % 3 == 0 ? gold : Color{255, 128, 110}, 0.95f);
      else if (y > cable && y < 25 && i % 4 == 2)
        row.mix(x + i, {255, 128, 110}, 0.3f);
    }
    for (int i : {14, 50})
      row.span(x + i - 1, x + i, {255, 128, 110});
    if (y == 24)  // headlights crossing
      for (int i = 0; i < 4; i++)
        row.mix(x + (int(cycle(ms, 9000) * 64) + i * 17) % 64, {255, 250, 220});
  }
  ferris_wheel(row, ms, at(198), 18, 9, pink, gold);
  if (y >= 19 && y <= GROUND) {
    row.mix(at(198) - (y - 18) / 2, {200, 120, 190});
    row.mix(at(198) + (y - 18) / 2, {200, 120, 190});
  }
  // Drive-in cinema: an old film flickering on the screen
  x = at(216);
  if (y >= 11 && y <= 22) {
    if (y == 11 || y == 22) {
      row.span(x, x + 26, ink);
    } else {
      float flicker = 0.85f + 0.15f * wave(ms, 370) * wave(ms, 910);
      row.span(x + 1, x + 25, Color{180, 200, 220} * flicker);
      int runner = x + 2 + int(cycle(ms, 6000) * 22);
      if (y == 21)
        row.span(x + 1, x + 25, Color{70, 80, 104});
      if (y == 16)
        row.span(runner, runner + 1, {30, 34, 56});
      if (y == 17 || y == 18)
        row.span(runner - 1, runner + 2, {30, 34, 56});
      if (y == 19 || y == 20)
        row.mix(runner + (ms / 180 % 2 ? 0 : 1) + (y == 20 ? (ms / 180 % 2 ? -1 : 1) : 0), {30, 34, 56});
    }
    row.mix(x, ink);
    row.mix(x + 26, ink);
  }
  if (y > 22 && y <= GROUND)
    for (int i : {4, 22})
      row.span(x + i, x + i + 1, ink);
  if (y == 28 || y == 29)
    for (int i = 0; i < 4; i++)
      row.span(x + i * 7 + (y == 28), x + i * 7 + 4 - (y == 28), y == 28 ? cyan * 0.6f : pink * 0.6f);
  // Water tower
  x = at(256);
  if (y >= 10 && y <= GROUND) {
    if (y < 13)
      row.span(x - (y - 9), x + (y - 9), {170, 70, 160});
    else if (y < 19)
      row.span(x - 4, x + 4, y == 15 ? pink : Color{128, 50, 140});
    else
      for (int s : {-1, 1})
        row.mix(x + s * (3 + (y - 19) / 5), {128, 50, 140});
  }
  // Theatre with chasing bulbs
  x = at(272);
  tower(row, ms, x, 30, 18, GROUND, {52, 14, 82}, 560, 0, 0);
  if (y >= 9 && y <= 17) {
    row.span(x + 4, x + 27, ink);
    sign(row, x + 6, 11, "MOTEL", pink, ms % 9000 < 200 ? 0.2f : 1.0f);
  }
  if (y >= 20 && y <= 23)
    for (int i = 0; i < 30; i++) {
      if (y == 20 || y == 23 || i == 0 || i == 29)
        row.mix(x + i, (i + y + ms / 200) % 3 ? Color{120, 60, 50} : gold);
      else
        row.mix(x + i, {255, 236, 200}, 0.75f);
    }
  // A sleepy sea monster in the canal
  x = at(322);
  if (y >= 26 && y <= GROUND)
    row.span(x - 10, x + 40, blend({40, 70, 150}, {20, 34, 100}, (y - 26) / 3.0f));
  {
    const Color scale{70, 200, 150};
    int bob = wave(ms, 5000) > 0 ? 1 : 0, l = y - bob;
    if (y <= 27) {
      if (l >= 15 && l <= 17)
        row.span(x - 3, x + 3, scale);
      if (l == 16)
        row.mix(x - 1, ms % 5200 < 220 ? scale : Color{255, 250, 180});
      if (l >= 18)
        row.span(x + 1 + (l > 22), x + 3 + (l > 22), scale * (l % 2 ? 1.0f : 0.8f));
      for (int k = 0; k < 2; k++) {
        int half = l == 22 ? 1 : l == 23 ? 3 : l >= 24 ? 4 : -1;
        if (half > 0)
          row.span(x + 13 + k * 12 - half, x + 13 + k * 12 + half, scale * (l % 2 ? 1.0f : 0.8f));
        if (l >= 25)
          row.span(x + 11 + k * 12, x + 15 + k * 12, {40, 70, 150});
      }
    }
  }
  // Road with traffic in the foreground
  if (y > GROUND) {
    row.fill({20, 6, 40});
    if (y == 30)
      for (int i = 0; i < 5; i++) {
        int car = int((cycle(ms, 7000 + i * 900, i * 2600)) * (W + 20)) - 10;
        car = i % 2 ? car : W - car;
        row.span(car, car + 3, i % 2 ? Color{255, 70, 80} : Color{255, 244, 210}, 0.9f);
      }
  }
  // A flying saucer that wanders overhead
  int ux = 88 + int(std::lround(24 * wave(ms, 31000))), uy = 5 + int(std::lround(1.6f * wave(ms, 6100)));
  if (y == uy - 1)
    row.span(ux - 1, ux + 1, {170, 250, 240});
  if (y == uy)
    row.span(ux - 4, ux + 4, {206, 200, 226});
  if (y == uy + 1)
    for (int i = -3; i <= 3; i += 2)
      row.mix(ux + i, (i + 3) / 2 % 2 == int(ms / 500 % 2) ? gold : pink);
  uint32_t beam = ms % 26000;
  if (beam < 5000 && y > uy + 1 && y < GROUND)
    row.span(ux - (y - uy) / 5, ux + (y - uy) / 5, {150, 255, 220}, 0.22f * clamp01(std::min(beam, 5000 - beam) / 700.0f));
}

// A rainy evening under the market's neon sign.
inline void market_street(Row &row, uint32_t ms, float) {
  const int y = row.y, curb = 25;
  const Color red{255, 44, 40}, warm{255, 184, 96};
  const float buzz = ms % 11000 < 120 || (ms % 11000 > 240 && ms % 11000 < 320) ? 0.35f : 1.0f;
  row.fill(blend({12, 18, 40}, {30, 34, 62}, y / 24.0f));
  if (y <= curb) {
    // Buildings up the hill on either side
    static const uint8_t HILL[][3] = {{0, 11, 5}, {11, 9, 9}, {104, 11, 8}, {115, 13, 4}};
    for (auto &b : HILL)
      tower(row, ms, b[0], b[1], b[2], curb, {22, 24, 48}, 600 + b[0], 34, 0.5f);
    // Glow around the sign
    if (y < 15)
      for (int x = 14; x < 110; x++)
        row.add(x, red, 0.10f * buzz * clamp01(1 - std::fabs(x - 62.0f) / 50) * clamp01(1 - std::fabs(y - 6.0f) / 10));
    // Sign lettering on its frame, with the clock beside it
    if (y == 9 || y == 14)
      row.span(24, 88, {70, 34, 44});
    if (y >= 9 && y < 15)
      for (int x = 26; x <= 86; x += 12)
        row.mix(x, {70, 34, 44});
    sign(row, 28, 3, "PUBLIC", red, buzz);
    sign(row, 56, 3, "MARKET", red, buzz);
    row.disc(95, 6, 5, red, buzz);
    row.disc(95, 6, 3.8f, {250, 240, 210}, 1);
    if (y >= 3 && y <= 6)
      row.mix(95, {40, 20, 30});
    if (y == 6)
      row.span(95, 97, {40, 20, 30});
    // Long market roof with lit stalls beneath
    if (y == 15 || y == 16)
      row.span(20, 103, y == 15 ? Color{66, 96, 88} : Color{40, 62, 62});
    if (y >= 17 && y < curb) {
      row.span(22, 101, blend({120, 74, 40}, {72, 42, 30}, (y - 17) / 7.0f));
      for (int s = 0; s < 8; s++) {
        int x = 23 + s * 10;
        row.mix(x - 1, {36, 24, 28});
        if (y == 17)
          row.mix(x + 4, {255, 240, 190});
        if (y == 18)
          row.span(x + 3, x + 5, warm, 0.8f);
        // Crates of flowers, fruit and fish
        static const Color GOODS[] = {{255, 90, 140}, {255, 170, 50}, {150, 210, 230}, {120, 210, 90}};
        if (y == 22 || y == 23)
          for (int i = 1; i < 8; i++)
            if (hash(s * 9 + i, y) % 4)
              row.mix(x + i, GOODS[(s + (hash(s * 9 + i, 7) % 5 == 0)) % 4], 0.85f);
        if (y == 24)
          row.span(x, x + 8, {58, 36, 28});
      }
    }
    if (y == curb)
      row.fill({52, 54, 72});
  } else {
    // Wet street: the sign and stalls smear downward
    row.fill({12, 14, 28});
    for (int x = 0; x < W; x++) {
      float shimmer = 0.6f + 0.4f * wave(ms, 1900 + hash(x, 120) % 1300, y * 500);
      if (x >= 22 && x <= 101)
        row.mix(x, (x - 23) % 10 > 1 && (x - 23) % 10 < 7 ? warm : Color{80, 44, 30}, 0.34f * shimmer);
      if (x >= 28 && x < 100 && hash(x / 2, 121) % 3 == 0)
        row.mix(x, red, 0.5f * shimmer * buzz);
    }
  }
  // People with umbrellas strolling past
  static const struct { uint16_t seconds; bool right; Color umbrella; } WALKERS[] = {{38, true, {230, 70, 80}}, {47, false, {80, 170, 240}}, {56, true, {250, 200, 80}}};
  for (uint32_t i = 0; i < 3; i++) {
    float p = cycle(ms, WALKERS[i].seconds * 1000u, i * 17000);
    int x = int((WALKERS[i].right ? p : 1 - p) * (W + 16)) - 8, l = y - 18;
    if (l == 0)
      row.span(x - 1, x + 1, WALKERS[i].umbrella);
    if (l == 1)
      row.span(x - 3, x + 3, WALKERS[i].umbrella * 0.85f);
    if (l == 2)
      row.mix(x, {220, 170, 140});
    if (l >= 3 && l <= 5)
      row.span(x - 1, x + 1, {34, 38, 66});
    if (l >= 6 && l <= 8)
      row.mix(ms / 260 % 2 ? x : x + (l & 1 ? 1 : -1), {24, 26, 48});
  }
  // Rain in front of everything
  for (uint32_t i = 0; i < 30; i++) {
    uint32_t period = 700 + hash(i, 122) % 600, shifted = ms + hash(i, 123) % period;
    int back = int(cycle(shifted, period) * (H + 6)) - 3 - y;
    if (back >= 0 && back < 3)
      row.mix(pick(hash(i, 124 + shifted / period), 0, W - 1), {170, 200, 240}, 0.4f * (1 - back / 3.0f));
  }
}

// Three houses in the snow, strung with colored lights, around a decorated tree.
inline void holiday_lights(Row &row, uint32_t ms, float phase) {
  const int y = row.y;
  static const Color BULBS[] = {{255, 60, 50}, {60, 220, 90}, {80, 140, 255}, {255, 190, 60}, {230, 90, 230}};
  row.fill(blend({8, 10, 34}, {28, 26, 62}, y / 28.0f));
  stars(row, ms, 14, 0.8f);
  moon(row, 113.5f, 7.5f, 4.5f, phase, 0.8f);
  auto bulb = [&](int x, uint32_t n) {
    const float on = 0.45f + 0.55f * clamp01(0.5f + wave(ms, 2600, (n % 3) * 867));
    row.mix(x, BULBS[n % 5] * on);
  };
  static const struct { int8_t x, w, top; Color wall; } HOUSES[] = {{6, 25, 13, {72, 40, 44}}, {39, 21, 15, {40, 52, 78}}, {88, 27, 13, {66, 52, 36}}};
  uint32_t seed = 0;
  for (auto &h : HOUSES) {
    seed++;
    const int mid = h.x + h.w / 2, up = y - (h.top - 7);
    if (up >= 0 && y < h.top) {  // roof, with snow along the slope
      const int half = up * (h.w / 2 + 2) / 6;
      row.span(mid - half, mid + half, {34, 28, 42});
      for (int k = 0; k < 2; k++) {
        row.mix(mid - half + k, {210, 218, 240});
        row.mix(mid + half - k, {210, 218, 240});
      }
    }
    if (y >= h.top && y < 27) {
      row.span(h.x, h.x + h.w - 1, h.wall);
      if (y == h.top)
        for (int x = h.x; x < h.x + h.w; x += 2)
          bulb(x, x / 2 + seed);
      const float warm = 0.9f + 0.1f * wave(ms, 3100, seed * 900);
      if (y >= h.top + 3 && y <= h.top + 6)
        for (int wx : {h.x + 3, h.x + h.w - 7})
          row.span(wx, wx + 3, Color{255, 190, 92} * warm);
      if (y >= 21)
        row.span(mid - 1, mid + 1, {120, 34, 34});
    }
  }
  // The tree
  const int cx = 73, up = y - 5;
  if (y == 4) {
    row.mix(cx, {255, 230, 120}, 0.7f + 0.3f * wave(ms, 1700));
  } else if (up >= 0 && y < 25) {
    const int half = 1 + (up % 7) + up / 7 * 2;
    row.span(cx - half, cx + half, {16, 84, 44});
    for (int x = cx - half; x <= cx + half; x++)
      if (hash(x, y * 7 + 3) % 5 == 0)
        bulb(x, hash(x, y));
  } else if (y >= 25 && y < 28) {
    row.span(cx - 1, cx + 1, {84, 52, 30});
  }
  if (y >= 27)
    row.fill(blend({196, 206, 236}, {120, 132, 180}, (y - 27) / 5.0f));
  else if (y == 26)
    for (int x = 0; x < W; x++)
      row.mix(x, {186, 196, 230}, hash(x / 5, 141) % 3 == 0 ? 1.0f : 0.0f);
}

// Fireworks over a dark skyline, mirrored in the water.
inline void fireworks(Row &row, uint32_t ms, float) {
  const int water = 25, y = row.y < water ? row.y : 2 * water - 1 - row.y - (row.y - water);
  static const Color HUES[] = {{255, 90, 80}, {90, 170, 255}, {255, 205, 90}, {120, 255, 150}, {240, 120, 255}, {240, 240, 255}};
  row.fill(blend({4, 5, 18}, {16, 16, 46}, row.y / 25.0f));
  if (row.y < water)
    stars(row, ms, 12, 0.5f);
  const float strength = row.y < water ? 1.0f : 0.4f;
  for (uint32_t i = 0; i < 4; i++) {
    const uint32_t period = 3600 + i * 430, shifted = ms + i * 1130, n = shifted / period, h = hash(n, 150 + i);
    const float t = float(shifted % period) / 1000.0f;
    const int cx = 14 + int(i) * 28 + pick(h, 0, 16), cy = pick(h >> 8, 6, 12);
    if (t < 0.8f) {  // the rocket going up
      const float ry = water - (water - cy) * std::sin(t / 0.8f * 1.5707963f);
      if (std::fabs(ry - y) < 1.0f)
        row.add(cx, {255, 210, 150}, 0.8f * strength);
      continue;
    }
    const float age = t - 0.8f, fade = clamp01(1.5f - age / 1.6f);
    if (fade <= 0)
      continue;
    const float reach = (8 + h % 4) * (1 - std::exp(-age * 2.6f)), fall = age * age * 1.1f;
    const Color c = HUES[(h >> 16) % 6];
    if (age < 0.12f)
      row.disc(cx, cy, 3, {255, 255, 240}, 0.8f * strength);
    for (int ring = 0; ring < 2; ring++) {
      const float r = reach * (ring ? 0.55f : 1.0f), dy = y - cy - fall;
      if (std::fabs(dy) > r + 1)
        continue;
      const int sparks = ring ? 9 : 18;
      for (int s = 0; s < sparks; s++) {
        const float angle = 6.2831853f * (s + 0.5f * ring) / sparks;
        if (std::fabs(std::sin(angle) * r - dy) < 0.6f)
          row.add(cx + int(std::lround(std::cos(angle) * r)), ring ? Color{255, 240, 200} : c,
                  fade * strength * (hash(s, ms / 90) % 4 == 0 ? 0.5f : 1.0f));
      }
    }
  }
  if (row.y < water) {
    for (int b = 0; b * 8 < W; b++) {
      const int top = water - 2 - int(hash(b, 160) % 7);
      if (row.y >= top)
        for (int x = b * 8; x < b * 8 + 7; x++)
          row.mix(x, x % 2 && row.y % 2 && hash(x, row.y * 3 + 161) % 3 == 0 ? Color{190, 140, 70} : Color{10, 11, 26});
    }
  } else if (row.y == water) {
    row.fill({20, 24, 52});
  }
}

// A big moon, bats, a crooked fence and flickering pumpkins.
inline void halloween(Row &row, uint32_t ms, float) {
  const int y = row.y;
  row.fill(blend({22, 8, 40}, {92, 34, 40}, y / 27.0f));
  stars(row, ms, 12, 0.5f);
  row.disc(92, 11, 13, {255, 130, 40}, 0.12f);
  row.disc(92, 11, 9, {255, 168, 74}, 1.0f);
  row.disc(89, 8, 2, {224, 134, 56}, 0.8f);
  row.disc(95, 13, 2.5f, {224, 134, 56}, 0.8f);
  static const char *const BAT[2][3] = {{"X.....X", "XX.X.XX", "..XXX.."}, {"..X.X..", ".XXXXX.", "XX.X.XX"}};
  for (uint32_t i = 0; i < 4; i++) {
    const int x = int(cycle(ms, 15000 + i * 2700, i * 5200) * (W + 20)) - 10;
    const int by = 3 + int(i) * 3 + int(std::lround(2 * wave(ms, 2300, i * 700))), line = y - by;
    if (line >= 0 && line < 3)
      for (int k = 0; k < 7; k++)
        if (BAT[(ms / 170 + i) % 2][line][k] == 'X')
          row.mix((i % 2 ? W - x : x) + k, {8, 4, 12});
  }
  auto ground = [](int x) { return 26 - int(std::lround(1.5f * std::sin(x * 0.05f) + std::sin(x * 0.11f + 1))); };
  // A bare tree
  if (y >= 7 && y < 27) {
    row.span(24, y > 20 ? 27 : 26, {12, 6, 14});
    static const int8_t LIMBS[][4] = {{24, 14, -1, 9}, {26, 12, 1, 8}, {24, 18, -1, 6}, {26, 17, 1, 9}};  // x, y, direction, length
    for (auto &l : LIMBS) {
      const int k = l[1] - y;
      if (k >= 0 && k * 2 < l[3]) {
        row.mix(l[0] + l[2] * k * 2, {12, 6, 14});
        row.mix(l[0] + l[2] * (k * 2 + 1), {12, 6, 14});
      }
    }
  }
  for (int x = 0; x < W; x++) {
    const int g = ground(x);
    if (x > 50 && x % 5 < 2 && y >= g - 5 - int(hash(x / 5, 170) % 2) && y < g)
      row.mix(x, {18, 10, 20});  // fence posts, then the rail between them
    if (x > 50 && y == g - 3)
      row.mix(x, {18, 10, 20});
    if (y >= g)
      row.mix(x, blend({24, 16, 26}, {10, 6, 12}, (y - g) / 6.0f));
  }
  static const char *const FACE[] = {"...S....", ".OOOOOO.", "OOYOOYOO", "OOOOOOOO", "OYOYYOYO", "OOYYYYOO", ".OOOOOO."};
  for (int n = 0; n < 4; n++) {
    static const uint8_t AT[] = {8, 44, 73, 112};
    const int line = y - (ground(AT[n] + 4) - 5);
    if (line < 0 || line > 6)
      continue;
    const float flicker = 0.75f + 0.25f * wave(ms, 700 + n * 130, n * 211) * wave(ms, 1900, n * 577);
    for (int k = 0; k < 8; k++) {
      const char c = FACE[line][k];
      if (c == 'O')
        row.mix(AT[n] + k, Color{226, 104, 20} * (k == 2 || k == 5 ? 0.8f : 1.0f));
      else if (c == 'Y')
        row.mix(AT[n] + k, Color{255, 226, 110} * flicker);
      else if (c == 'S')
        row.mix(AT[n] + k, {60, 120, 40});
    }
  }
}

// Real rain or snow falling in front of a scene that doesn't have its own.
inline void falling(Row &row, uint32_t ms, Weather weather) {
  const bool snow = weather == SNOW;
  for (uint32_t i = 0; i < (snow ? 40u : 26u); i++) {
    const uint32_t period = snow ? 5200 + hash(i, 180) % 3600 : 700 + hash(i, 181) % 600, shifted = ms + hash(i, 182) % period;
    const int len = snow ? 1 : 3, back = int(cycle(shifted, period) * (H + 6)) - 3 - row.y;
    if (back < 0 || back >= len)
      continue;
    int x = pick(hash(i, 183 + shifted / period), 0, W - 1);
    if (snow)
      x += int(std::lround(2 * wave(ms, 3400, i * 610)));
    row.mix(x, snow ? Color{235, 240, 255} : Color{170, 200, 240}, snow ? 0.85f : 0.4f * (1 - back / 3.0f));
  }
}
inline bool has_own_weather(Scene s) { return s == RAINY_WINDOW || s == MARKET_STREET || s == SNOWY_CABIN; }

// The scene for a holiday, or SCENE_COUNT on any other day.
inline Scene holiday_scene(int month, int day) {
  if ((month == 12 && day == 31) || (month == 1 && day == 1) || (month == 7 && day == 4))
    return FIREWORKS;
  if (month == 12 && day >= 10 && day <= 30)
    return HOLIDAY_LIGHTS;
  if (month == 10 && day >= 24)
    return HALLOWEEN;
  return SCENE_COUNT;
}

// ---- Choosing and drawing ----

// Shuffles the everyday scenes, shows each once, then reshuffles, never repeating one two nights running.
// Pass a day number that changes at noon so a scene lasts the whole night.
inline Scene scene_for_night(int32_t night) {
  uint32_t n = uint32_t(night), round = n / SHUFFLE_COUNT;
  auto shuffle = [](uint32_t round, int *order) {
    for (int i = 0; i < SHUFFLE_COUNT; i++)
      order[i] = i;
    for (int i = SHUFFLE_COUNT - 1; i > 0; i--)
      std::swap(order[i], order[hash(round, 80 + i) % (i + 1)]);
  };
  int order[SHUFFLE_COUNT], before[SHUFFLE_COUNT];
  shuffle(round, order);
  if (round > 0) {
    shuffle(round - 1, before);
    if (before[SHUFFLE_COUNT - 1] == order[0])
      std::swap(order[0], order[1]);
  }
  return Scene(order[n % SHUFFLE_COUNT]);
}

// Calls put(x, y, r, g, b) for every pixel, black ones included, so a frame can be painted straight
// over an old one without clearing it first.
template<typename Put> void draw(Scene scene, uint32_t ms, int64_t unix_time, Put put, Weather weather = DRY) {
  const float phase = moon_phase(unix_time);
  Row row;
  for (row.y = 0; row.y < H; row.y++) {
    switch (scene) {
      case RAINY_WINDOW: rainy_window(row, ms, phase); break;
      case CITY_TRAIN: city_train(row, ms, phase); break;
      case DRIFTING_CLOUDS: drifting_clouds(row, ms, phase); break;
      case MOUNTAIN_LAKE: mountain_lake(row, ms, phase); break;
      case SNOWY_CABIN: snowy_cabin(row, ms, phase); break;
      case SEATTLE_SKYLINE: seattle_skyline(row, ms, phase); break;
      case NEON_CITY: neon_city(row, ms, phase); break;
      case MARKET_STREET: market_street(row, ms, phase); break;
      case HOLIDAY_LIGHTS: holiday_lights(row, ms, phase); break;
      case FIREWORKS: fireworks(row, ms, phase); break;
      case HALLOWEEN: halloween(row, ms, phase); break;
      default: clear_sky(row, ms, phase); break;
    }
    if (weather != DRY && !has_own_weather(scene))
      falling(row, ms, weather);
    for (int x = 0; x < W; x++) {
      const Color &c = row.px[x];
      auto byte = [](float v) { return uint8_t(std::clamp(v, 0.0f, 255.0f)); };
      put(x, row.y, byte(c.r), byte(c.g), byte(c.b));
    }
  }
}

}  // namespace night_scenes
