/* SPDX-License-Identifier: GPL-2.0-or-later */
// Single-player adapter. The supervisor has already authenticated the IWAD.
#include "console_image.h"
#include "doomdef.h"
#include "i_system.h"
#include "i_video.h"
#include "m_argv.h"
#include "s_sound.h"
#include "v_video.h"
#include <stdarg.h>
#include <stdlib.h>

wad_file_t *W_OpenFile(const char *name)
{
    static wad_file_t file;
    file.path = name;
    file.length = session_image().size;
    return &file;
}

size_t W_Read(wad_file_t *file, unsigned offset, void *buffer, size_t bytes)
{
    if (offset > file->length || bytes > file->length - offset)
        return 0;
    memcpy(buffer, session_image().bytes + offset, bytes);
    return bytes;
}

void W_CloseFile(wad_file_t *file)
{
}
void V_BeginRead(size_t bytes)
{
}

void I_Error(const char *fmt, ...)
{
    va_list args;
    va_start(args, fmt);
    printf("Heretic: ");
    vprintf(fmt, args);
    va_end(args);
    puts("");
    exit(EXIT_FAILURE);
}

void I_Quit(void)
{
    exit(EXIT_SUCCESS);
}

void *I_Realloc(void *ptr, size_t size)
{
    void *p = realloc(ptr, size);
    if (!p && size)
        I_Error("Out of memory");
    return p;
}

byte *I_ZoneBase(int *size)
{
    *size = 6 * 1024 * 1024;
    return I_Realloc(NULL, *size);
}

// No command line, DeHackEd overrides, screenshots or host filesystem.
static char *args[] = {"heretic", NULL};
char **myargv = args;
int M_CheckParm(const char *arg)
{
    return 0;
}
int M_CheckParmWithArgs(const char *arg, int n)
{
    return 0;
}
boolean M_ParmExists(const char *arg)
{
    return false;
}
boolean D_NonVanillaPlayback(boolean enabled, int lump, const char *feature)
{
    return false;
}
const char *DEH_String(const char *s)
{
    return s;
}
void DEH_printf(const char *fmt, ...)
{
    va_list args;
    va_start(args, fmt);
    vprintf(fmt, args);
    va_end(args);
}
void DEH_snprintf(char *out, size_t n, const char *fmt, ...)
{
    va_list args;
    va_start(args, fmt);
    vsnprintf(out, n, fmt, args);
    va_end(args);
}

int I_GetPaletteIndex(int r, int g, int b)
{
    const byte *pal = W_CacheLumpName("PLAYPAL", PU_STATIC);
    int closest = 0, best = INT_MAX;
    for (int i = 0; i < 256; ++i)
    {
        int red = r - pal[3 * i], green = g - pal[3 * i + 1],
            blue = b - pal[3 * i + 2];
        int d = red * red + green * green + blue * blue;
        if (d < best)
        {
            best = d;
            closest = i;
        }
    }
    return closest;
}

int usemouse = 1;
int use_analog, joystick_look_sensitivity, joystick_move_sensitivity,
    joystick_turn_sensitivity;
int mouse_threshold;
float mouse_acceleration;
unsigned joywait;
void I_StartTextInput(int x1, int y1, int x2, int y2)
{
}
void I_StopTextInput(void)
{
}
void I_Tactile(int on, int off, int total)
{
}
void I_DisplayFPSDots(boolean on)
{
}

boolean chatmodeon;
void CT_Drawer(void)
{
}
boolean CT_Responder(event_t *ev)
{
    return false;
}
void CT_Ticker(void)
{
}
char CT_dequeueChatChar(void)
{
    return 0;
}

int snd_MaxVolume, snd_MusicVolume;
void S_Start(void)
{
}
void S_StartSong(int song, boolean loop)
{
}
void S_StartSound(void *source, int id)
{
}
void S_StartSoundAtVolume(void *source, int id, int volume)
{
}
void S_StopSound(void *source)
{
}
void S_PauseSound(void)
{
}
void S_ResumeSound(void)
{
}
void S_GetChannelInfo(SoundInfo_t *s)
{
    memset(s, 0, sizeof(*s));
}
void S_SetMaxVolume(boolean full)
{
}
void S_SetMusicVolume(void)
{
}
