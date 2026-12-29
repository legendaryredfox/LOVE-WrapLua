/* The console's own on-screen keyboard. native.osk(title, text, limit) runs it between two frames and returns what was written as UTF-8,
   or nil when the player cancelled. The keyboard is drawn over the last picture of the game; the mixer thread plays on. */
#include <pspkernel.h>
#include <pspctrl.h>
#include <pspdisplay.h>
#include <pspge.h>
#include <pspgu.h>
#include <psputility.h>
#include <malloc.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "text.h"

int host_exit_wanted(void);
void eng_screen_begin(void);   /* engine.c: a list that draws to the screen */
void eng_screen_end(void);     /* runs it */
unsigned eng_screen_offset(void);   /* of the buffer it draws into, in video memory */
void eng_flip(void);           /* shows it at the next vertical sync */

#define LIMIT 512   /* characters */
#define TITLE 64

/* UTF-8 to the 16 bit characters of the dialog, ended by a 0; what does not fit in 16 bits is left out */
static void to_wide(const char *s, unsigned short *out, int max) {
    const unsigned char *p = (const unsigned char *)s;
    int n = 0;
    while (*p && n < max) { int c = eng_utf8(&p); if (c > 0 && c < 0x10000) out[n++] = (unsigned short)c; }
    out[n] = 0;
}
static void push_utf8(lua_State *L, const unsigned short *s) {
    luaL_Buffer b; luaL_buffinit(L, &b);
    for (; *s; s++) {
        unsigned c = *s;
        if (c < 0x80) luaL_addchar(&b, (char)c);
        else {
            if (c < 0x800) luaL_addchar(&b, (char)(0xC0 | c >> 6));
            else { luaL_addchar(&b, (char)(0xE0 | c >> 12)); luaL_addchar(&b, (char)(0x80 | (c >> 6 & 63))); }
            luaL_addchar(&b, (char)(0x80 | (c & 63)));
        }
    }
    luaL_pushresult(&b);
}
/* the picture on the screen, or NULL without memory for it: then the keyboard is over black */
static uint32_t *screen_copy(void) {
    void *top = NULL; int bw = 0, fmt = 0;
    if (sceDisplayGetFrameBuf(&top, &bw, &fmt, PSP_DISPLAY_SETBUF_NEXTFRAME) != 0 || !top || bw != 512) return NULL;
    uint32_t *copy = memalign(64, 512 * 272 * 4);
    if (!copy) return NULL;
    sceKernelDcacheWritebackInvalidateRange(copy, 512 * 272 * 4);
    eng_screen_begin();
    sceGuCopyImage(GU_PSM_8888, 0, 0, 480, 272, 512, (void *)(0x04000000 | ((uintptr_t)top & 0x1FFFFF)), 0, 0, 512, copy);
    eng_screen_end();
    return copy;
}

static int l_osk(lua_State *L) {
    static PspGeContext __attribute__((aligned(16))) context;   /* the dialog draws with a state of its own */
    unsigned short title[TITLE + 1], *text;
    int limit = luaL_optint(L, 3, 128), language = PSP_SYSTEMPARAM_LANGUAGE_ENGLISH, swap = 1, closing = 0;
    if (limit < 1) limit = 1;
    if (limit > LIMIT) limit = LIMIT;
    to_wide(luaL_optstring(L, 1, ""), title, TITLE);
    const char *before = luaL_optstring(L, 2, "");
    text = lua_newuserdata(L, 2 * (limit + 1) * sizeof *text);   /* what is there, then what comes back */
    unsigned short *out = text + limit + 1;
    to_wide(before, text, limit);
    out[0] = 0;

    SceUtilityOskData data; memset(&data, 0, sizeof data);
    data.language = PSP_UTILITY_OSK_LANGUAGE_DEFAULT;
    data.inputtype = PSP_UTILITY_OSK_INPUTTYPE_ALL;
    data.lines = 1;
    data.desc = title; data.intext = text; data.outtext = out;
    data.outtextlength = limit + 1; data.outtextlimit = limit;
    SceUtilityOskParams params; memset(&params, 0, sizeof params);
    sceUtilityGetSystemParamInt(PSP_SYSTEMPARAM_ID_INT_LANGUAGE, &language);
    sceUtilityGetSystemParamInt(PSP_SYSTEMPARAM_ID_INT_UNKNOWN, &swap);   /* which of circle and cross confirms */
    params.base.size = sizeof params;
    params.base.language = language; params.base.buttonSwap = swap;
    params.base.graphicsThread = 17; params.base.accessThread = 19; params.base.fontThread = 18; params.base.soundThread = 16;
    params.datacount = 1; params.data = &data;

    sceGuSync(0, 0);
    uint32_t *picture = screen_copy();
    sceGeSaveContext(&context);
    int started = sceUtilityOskInitStart(&params) >= 0;
    while (started) {
        eng_screen_begin();
        if (picture) sceGuCopyImage(GU_PSM_8888, 0, 0, 480, 272, 512, picture, 0, 0, 512, (void *)(0x04000000 + eng_screen_offset()));
        else { sceGuClearColor(0xFF000000); sceGuClear(GU_COLOR_BUFFER_BIT); }
        eng_screen_end();
        int status = sceUtilityOskGetStatus();
        if (status == PSP_UTILITY_DIALOG_VISIBLE) {
            if (host_exit_wanted() && !closing) { closing = 1; sceUtilityOskShutdownStart(); }
            else sceUtilityOskUpdate(1);
        } else if (status == PSP_UTILITY_DIALOG_QUIT) { if (!closing) { closing = 1; sceUtilityOskShutdownStart(); } }
        else if (status == PSP_UTILITY_DIALOG_NONE) started = 0;
        eng_flip();
    }
    sceGeRestoreContext(&context);
    free(picture);
    /* the button that closed the keyboard is not one the game should see */
    SceCtrlData pad;
    for (int i = 0; i < 120; i++) {
        sceCtrlPeekBufferPositive(&pad, 1);
        if (!(pad.Buttons & 0xF3F9)) break;
        sceDisplayWaitVblankStart();
    }
    if (host_exit_wanted() || data.result == PSP_UTILITY_OSK_RESULT_CANCELLED || !closing) { lua_pushnil(L); return 1; }
    push_utf8(L, out[0] || data.result == PSP_UTILITY_OSK_RESULT_CHANGED ? out : text);
    return 1;
}
void osk_register(lua_State *L) { lua_pushcfunction(L, l_osk); lua_setfield(L, -2, "osk"); }
