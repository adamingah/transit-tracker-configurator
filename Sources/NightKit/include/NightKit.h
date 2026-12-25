#pragma once
#include <stdbool.h>
#include <stdint.h>
// Plain C doorway to the firmware's own scene and dimming code.
#ifdef __cplusplus
extern "C" {
#endif
int night_scene_count(void);
const char *_Nonnull night_scene_name(int scene);
int night_scene_for_night(int32_t night);
/// Draws into 128 * 32 RGB bytes.
void night_scene_draw(int scene, uint32_t ms, int64_t unix_time, uint8_t *_Nonnull rgb);
double night_moon_phase(int64_t unix_time);
bool night_sun_is_down(int64_t unix_time, double latitude, double longitude);
#ifdef __cplusplus
}
#endif
