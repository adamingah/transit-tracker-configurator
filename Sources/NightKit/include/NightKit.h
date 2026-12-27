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
/// Weather is 0 for dry, 1 for rain, 2 for snow.
void night_scene_draw(int scene, uint32_t ms, int64_t unix_time, int weather, uint8_t *_Nonnull rgb);
/// The scene for a holiday, or -1.
int night_holiday_scene(int month, int day);
int night_shuffle_count(void);
/// `day` is 0 for Sunday, `minute` is minutes after midnight.
bool tracker_profile_is_active(const char *_Nonnull rule, int day, int minute);
double night_moon_phase(int64_t unix_time);
bool night_sun_is_down(int64_t unix_time, double latitude, double longitude);
#ifdef __cplusplus
}
#endif
