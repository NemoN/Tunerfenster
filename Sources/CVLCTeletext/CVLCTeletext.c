#include "CVLCTeletext.h"
#include <dlfcn.h>
#include <stdlib.h>

// ABI of the pinned 64-bit VLCKit 3 framework,
// through psz_language of libvlc_media_track_t. Match elementary stream IDs, not array indices.
typedef struct {
    uint32_t codec, original_fourcc;
    int id, type, profile, level;
    void *format;
    unsigned bitrate;
    char *language;
} Track;
typedef union { int64_t integer; bool boolean; void *object; } Value;
typedef struct { int type; int count; Value *values; } ObjectList;

struct TFTeletextAPI {
    unsigned (*tracks_get)(void *, Track ***);
    void (*tracks_release)(Track **, unsigned);
    void (*select)(void *, int);
    int (*requested_page)(void *);
    ObjectList *(*children)(void *);
    void (*release_list)(ObjectList *);
    int (*var_type)(void *, const char *);
    int (*var_set_checked)(void *, const char *, int, Value);
};

TFTeletextAPI *tf_teletext_load(void *framework) {
    TFTeletextAPI *api = malloc(sizeof(*api));
    if (!api) return NULL;
    *api = (TFTeletextAPI){
        .tracks_get = dlsym(framework, "libvlc_media_tracks_get"),
        .tracks_release = dlsym(framework, "libvlc_media_tracks_release"),
        .select = dlsym(framework, "libvlc_video_set_teletext"),
        .requested_page = dlsym(framework, "libvlc_video_get_teletext"),
        .children = dlsym(framework, "vlc_list_children"),
        .release_list = dlsym(framework, "vlc_list_release"),
        .var_type = dlsym(framework, "var_Type"),
        .var_set_checked = dlsym(framework, "var_SetChecked")
    };
    if (api->tracks_get && api->tracks_release && api->select && api->requested_page && api->children &&
        api->release_list && api->var_type && api->var_set_checked) return api;
    free(api);
    return NULL;
}

void tf_teletext_release(TFTeletextAPI *api) { free(api); }

bool tf_subtitle_metadata(const TFTeletextAPI *api, void *media, TFSubtitleVisitor visit, void *context) {
    if (!api || !media) return false;
    Track **tracks = NULL;
    unsigned count = api->tracks_get(media, &tracks);
    bool available = false;
    const uint32_t telx = 't' | ('e' << 8) | ('l' << 16) | ('x' << 24);
    for (unsigned i = 0; i < count; i++) {
        const Track *track = tracks[i];
        if (!track || track->type != 2) continue; // libvlc_track_text
        bool teletext = track->codec == telx;
        available |= teletext;
        visit(context, track->id, track->language, teletext);
    }
    if (tracks) api->tracks_release(tracks, count);
    return available;
}

void tf_teletext_select(const TFTeletextAPI *api, void *player, int32_t page_or_key) {
    if (api) api->select(player, page_or_key);
}

int32_t tf_teletext_requested_page(const TFTeletextAPI *api, void *player) {
    return api->requested_page(player);
}

void tf_teletext_restore_page(const TFTeletextAPI *api, void *player, int32_t page) {
    // set_teletext(0) also clears the player's inherited page for future
    // teletext subtitles. Restore that value without selecting a teletext ES.
    const int vlc_var_integer = 0x30;
    api->var_set_checked(player, "vbi-page", vlc_var_integer, (Value){.integer = page});
}

// libVLC 3 exposes page selection publicly, but opacity is a variable on the
// active zvbi decoder. Child snapshots retain each object during traversal.
bool tf_teletext_set_opaque(const TFTeletextAPI *api, void *player, bool opaque) {
    if (!api || !player) return false;
    const int vlc_var_bool = 0x20;
    if (api->var_type(player, "vbi-opaque") && api->var_type(player, "vbi-level") &&
        api->var_type(player, "vbi-page")) {
        return api->var_set_checked(player, "vbi-opaque", vlc_var_bool,
                                    (Value){.boolean = opaque}) == 0;
    }
    ObjectList *children = api->children(player);
    if (!children) return false;
    bool applied = false;
    for (int i = 0; i < children->count && !applied; i++) {
        applied = tf_teletext_set_opaque(api, children->values[i].object, opaque);
    }
    api->release_list(children);
    return applied;
}
