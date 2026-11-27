/* SPDX-License-Identifier: MIT */
/* tables_pc.c — core/tables.h の PC 版。build/ の .bin（ROM に入るのと同じもの）を読む */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "core/tables.h"
#include "core/save.h"

SaveData g_save;

/* 本体の時計（RTC）の PC 版。テストが g_pc_rtc に日時を入れる */
#include "sys/rtc.h"
DateTime g_pc_rtc;
void rtc_read(DateTime *dt) { *dt = g_pc_rtc; }

/* セーブディスクの PC 版: g_pc_disk（2DD のイメージ）に読み書きする。NULL ならディスク無し */
#include "sys/disk.h"
#include "core/fat12.h"
FatInfo g_fat;
u8 g_sector[512];
u8 *g_pc_disk;
u16 g_pc_disk_secs;
u16 g_pc_reads, g_pc_writes;
u8 g_pc_media;                         /* 最後に disk_media で決めたメディア ID（テストが見る） */
void disk_media(u8 media) { g_pc_media = media; }
u8 disk_read(u16 sector, u8 count, u8 *buf)
{
    if (!g_pc_disk) return DISK_NODISK;
    if (sector + count > g_pc_disk_secs) return DISK_ERROR;
    memcpy(buf, g_pc_disk + (size_t)sector * 512, (size_t)count * 512);
    g_pc_reads++;
    return DISK_OK;
}
u8 disk_write(u16 sector, u8 count, u8 *buf)
{
    if (!g_pc_disk) return DISK_NODISK;
    if (sector + count > g_pc_disk_secs) return DISK_ERROR;
    memcpy(g_pc_disk + (size_t)sector * 512, buf, (size_t)count * 512);
    g_pc_writes++;
    return DISK_OK;
}

static unsigned char *load(const char *name)
{
    static unsigned char *cache[32];
    static const char *names[32];
    char path[256];
    FILE *f;
    long n;
    int i;
    for (i = 0; i < 32 && names[i]; i++) if (!strcmp(names[i], name)) return cache[i];
    snprintf(path, sizeof path, "build/%s", name);
    f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "tables_pc: %s が無い（make を先に）\n", path); exit(2); }
    fseek(f, 0, SEEK_END); n = ftell(f); fseek(f, 0, SEEK_SET);
    cache[i] = malloc((size_t)n);
    if (fread(cache[i], 1, (size_t)n, f) != (size_t)n) exit(2);
    fclose(f);
    names[i] = name;
    return cache[i];
}

static u16 cnt(const char *name) { unsigned char *b = load(name); return (u16)(b[0] | b[1] << 8); }
static void rec(const char *name, u16 index, void *out, size_t size)
{
    memcpy(out, load(name) + 2 + index * size, size);
}

u16 tbl_card_count(void) { return cnt("cards.bin"); }
u8 tbl_card(u16 id, CardRec *out)
{
    if (id == 0 || id > cnt("cards.bin")) return 0;
    rec("cards.bin", id - 1, out, sizeof *out);
    return 1;
}
void tbl_area(u8 a, AreaRec *out)    { rec("areas.bin", a - 1, out, sizeof *out); }
void tbl_stage(u16 n, StageRec *out) { rec("stages.bin", n - 1, out, sizeof *out); }
void tbl_gacha(u8 id, GachaRec *out) { rec("gacha.bin", id - 1, out, sizeof *out); }
void tbl_login(u8 d, LoginRec *out)  { rec("login.bin", d - 1, out, sizeof *out); }
void tbl_course(u8 id, CourseRec *out) { rec("courses.bin", id - 1, out, sizeof *out); }
void tbl_pack(u8 id, PackRec *out)     { rec("packs.bin", id - 1, out, sizeof *out); }
void tbl_event(u8 id, EventRec *out)   { rec("events.bin", id - 1, out, sizeof *out); }
void tbl_evstage(u8 i, EvStageRec *out)   { rec("evstages.bin", i, out, sizeof *out); }
void tbl_evreward(u8 i, EvRewardRec *out) { rec("evrewards.bin", i, out, sizeof *out); }
void tbl_timeline(u8 i, TimelineRec *out) { rec("timeline.bin", i, out, sizeof *out); }
void tbl_npc(u16 i, NpcRec *out)
{
    unsigned char *b = load(i < NPC_PER_PAGE ? "npc0.bin" : "npc1.bin");
    memcpy(out, b + (i % NPC_PER_PAGE) * sizeof *out, sizeof *out);
}
u16 tbl_npc_by_power(u16 rank) { unsigned char *b = load("npcpow.bin"); return (u16)(b[rank * 2] | b[rank * 2 + 1] << 8); }

/* 運営モードの 1000 人の状態（ROM では VRAM の画面の外） */
#include "core/opsim.h"
static u8 ops_mem[OPS_MEM_SIZE];
void ops_mem_read(u16 off, u8 n, u8 *buf) { memcpy(buf, ops_mem + off, n); }
void ops_mem_write(u16 off, u8 n, const u8 *buf) { memcpy(ops_mem + off, buf, n); }
