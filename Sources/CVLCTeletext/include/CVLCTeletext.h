#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct TFTeletextAPI TFTeletextAPI;
TFTeletextAPI *tf_teletext_load(void *framework);
void tf_teletext_release(TFTeletextAPI *api);
typedef void (*TFTrackVisitor)(void *context, int32_t id, const char *language, bool audio, bool teletext);
bool tf_track_metadata(const TFTeletextAPI *api, void *media, TFTrackVisitor visit, void *context);
void tf_teletext_select(const TFTeletextAPI *api, void *player, int32_t page_or_key);
int32_t tf_teletext_requested_page(const TFTeletextAPI *api, void *player);
void tf_teletext_restore_page(const TFTeletextAPI *api, void *player, int32_t page);
bool tf_teletext_set_opaque(const TFTeletextAPI *api, void *player, bool opaque);
double tf_display_aspect(const TFTeletextAPI *api, void *media);

typedef struct {
    double fps;
    int scan; // -1 unknown, 0 progressive, 1 interlaced
    int filter; // -1 unknown, 0 off, 1 auto (X), 2 Bob, 3 Yadif, 4 Yadif 2x
} TFVideoInfo;
TFVideoInfo tf_video_info(const TFTeletextAPI *api, void *player, void *media);
void tf_deinterlace(const TFTeletextAPI *api, void *player, int state, const char *mode);
