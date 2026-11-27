/* SPDX-License-Identifier: MIT */
/* disk.h — PHYDIO 経由の論理セクタ読み書き（仕様 §5.1）。ファイルシステムは使わない */
#ifndef DISK_H
#define DISK_H
#include "../types.h"
#define DISK_OK      0
#define DISK_WPROT   1
#define DISK_NODISK  2
#define DISK_CRC     3
#define DISK_ERROR   4
#define DISK_NOFDD   5
#define DISK_NEWFILE 6   /* セーブのファイルが無いディスク。作ってよいかを聞く（savedisk_save） */
u8 disk_read(u16 sector, u8 count, u8 *buf);
u8 disk_write(u16 sector, u8 count, u8 *buf);
#define MEDIA_2DD 0xF9   /* 両面 720KB（turboR の内蔵ドライブの標準） */
#define MEDIA_1DD 0xF8   /* 片面 360KB */
void disk_media(u8 media);   /* PHYDIO に渡すメディア ID（論理セクタをトラックと面へ割り当てる形）。fat_open がブートセクタから決める */
#endif
