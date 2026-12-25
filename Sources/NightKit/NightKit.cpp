#include "NightKit.h"
#include <cstring>
#include "night_dimming.h"
#include "night_scenes.h"

int night_scene_count(void) { return night_scenes::SCENE_COUNT; }
const char *night_scene_name(int scene) { return night_scenes::SCENE_NAMES[scene]; }
int night_scene_for_night(int32_t night) { return night_scenes::scene_for_night(night); }
void night_scene_draw(int scene, uint32_t ms, int64_t unix_time, uint8_t *rgb) {
  std::memset(rgb, 0, night_scenes::W * night_scenes::H * 3);
  night_scenes::draw(night_scenes::Scene(scene), ms, unix_time, [rgb](int x, int y, uint8_t r, uint8_t g, uint8_t b) {
    uint8_t *p = rgb + (y * night_scenes::W + x) * 3;
    p[0] = r, p[1] = g, p[2] = b;
  });
}
double night_moon_phase(int64_t unix_time) { return night_scenes::moon_phase(unix_time); }
bool night_sun_is_down(int64_t t, double lat, double lon) { return night_dimming::sun_is_down(t, lat, lon); }
