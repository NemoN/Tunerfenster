#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct TFTeletextAPI TFTeletextAPI;
TFTeletextAPI *tf_teletext_load(void *framework);
void tf_teletext_release(TFTeletextAPI *api);
typedef void (*TFSubtitleVisitor)(void *context, int32_t id, const char *language, bool teletext);
bool tf_subtitle_metadata(const TFTeletextAPI *api, void *media, TFSubtitleVisitor visit, void *context);
void tf_teletext_select(const TFTeletextAPI *api, void *player, int32_t page_or_key);
int32_t tf_teletext_requested_page(const TFTeletextAPI *api, void *player);
void tf_teletext_restore_page(const TFTeletextAPI *api, void *player, int32_t page);
bool tf_teletext_set_opaque(const TFTeletextAPI *api, void *player, bool opaque);
