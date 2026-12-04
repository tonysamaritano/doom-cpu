/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Tiny Commands' no-audio game interface. */
#include "doom/s_sound.h"
#include "i_sound.h"

int snd_channels;
int sfxVolume, musicVolume;

void I_BindSoundVariables(void)
{
}

void I_InitMusic(void)
{
}

void I_InitSound(boolean use_sfx_prefix)
{
    (void)use_sfx_prefix;
}

void S_Init(int sfx, int music)
{
    (void)sfx;
    (void)music;
}

void S_Shutdown(void)
{
}
void S_Start(void)
{
}

void S_StartUnpositionedSound(int sound)
{
    (void)sound;
}

void S_StartSound(xy_positioned_t *origin, int sound)
{
    (void)origin;
    (void)sound;
}

void S_StartObjSound(mobj_t *origin, int sound)
{
    (void)origin;
    (void)sound;
}

void S_StopSound(xy_positioned_t *origin)
{
    (void)origin;
}

void S_StopObjSound(mobj_t *origin)
{
    (void)origin;
}

void S_StartMusic(int music)
{
    (void)music;
}

void S_ChangeMusic(int music, int looping)
{
    (void)music;
    (void)looping;
}

boolean S_MusicPlaying(void)
{
    return false;
}

void S_StopMusic(void)
{
}
void S_PauseSound(void)
{
}
void S_ResumeSound(void)
{
}

void S_UpdateSounds(mobj_t *listener)
{
    (void)listener;
}

void S_SetMusicVolume(int volume)
{
    (void)volume;
}

void S_SetSfxVolume(int volume)
{
    (void)volume;
}
