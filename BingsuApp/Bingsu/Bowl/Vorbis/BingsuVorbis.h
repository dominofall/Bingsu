// 긴 곡 빙수가 틀기(BowlMusic.swift)가 쓰는 stb_vorbis 선언만 Swift 에 보인다 (구현은 stb_vorbis.c)
#ifndef BINGSU_VORBIS_H
#define BINGSU_VORBIS_H
#define STB_VORBIS_HEADER_ONLY
#include "stb_vorbis.c"
#undef STB_VORBIS_HEADER_ONLY
#endif
