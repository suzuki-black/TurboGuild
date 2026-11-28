# SPDX-License-Identifier: MIT
# TurboGuild — ASCII8 メガROM のビルド定義
#
#   make          英語版 bin/TurboGuild.rom と bin/save.dsk（既定は英語）
#   make LANG=ja  日本語版 bin/TurboGuild_ja.rom
#   make test     core/ の PC 単体テスト (gcc)
#   make run      openMSX (FS-A1ST, FDD あり) で起動
#   make check    ヘッドレスで起動しスクリーンショットと自己診断を取る
#   make check-nodisk  ディスク無しでも起動して遊べることを確認
#   make check-msx2  MSX2 機種で「turboR 専用」表示を確認
#   make play     30 分の自動プレイ（Phase1 の受け入れ）。DURATION=秒 で短くできる
#   make sim      経済シミュレーション（Phase3 の受け入れ）
#   （英訳は data/lang/en.tsv。足りなければ en.missing.tsv に出して止まる。どの make も LANG=ja を付ければ日本語版で動く）
#   make clean
.DELETE_ON_ERROR:

CC       := sdcc
AS       := sdasz80
PYTHON   := python3
OPENMSX  := openmsx
# 自動の検査は作者の settings.xml のコピーで起動する。openMSX は終了時に設定を書き戻すので、
# そのまま起動すると作者の環境（音量・samples など）を上書きしてしまう。
# 手で遊ぶ make run は、遊ぶ用の設定ファイル（PLAY_SETTINGS）があればそれで起動する（無ければ openMSX の既定の設定）
PLAY_SETTINGS ?= $(HOME)/.openMSX/share/settings_play.xml
OMSX_SETTINGS = $(abspath $(B))/openmsx_settings.xml
OMSX_COPY = cp $(HOME)/.openMSX/share/settings.xml $(OMSX_SETTINGS) 2>/dev/null || printf "<!DOCTYPE settings SYSTEM 'settings.dtd'>\n<settings>\n  <settings/>\n</settings>\n" > $(OMSX_SETTINGS)
OPENMSX_T = $(OPENMSX) -setting $(OMSX_SETTINGS)
MACHINE  ?= Panasonic_FS-A1ST
MACHINE_MSX2 ?= C-BIOS_MSX2_JP

B        := build
DSK      := bin/save.dsk
BANKSMK  := $(B)/banks.mk

# 言語（DECISIONS #77, #80）。既定は英語。文字列の元は日本語で、ほかの言語は文字列のページと
# #ifdef LANG_xx の部分だけが違う。英語版を bin/TurboGuild.rom、ほかは bin/TurboGuild_<言語>.rom に出す
LANG     ?= en
ifeq ($(LANG),ja)
OBJ      := $(B)/obj
ROM      := bin/TurboGuild_ja.rom
IHX      := $(B)/kernel.ihx
LANGFLAG :=
TEXTSTAMP :=
else
OBJ      := $(B)/obj-$(LANG)
ROM      := bin/TurboGuild$(if $(filter en,$(LANG)),,_$(LANG)).rom
IHX      := $(B)/kernel-$(LANG).ihx
LANGFLAG := -DLANG_$(shell echo $(LANG) | tr a-z A-Z)
TEXTSTAMP := $(B)/$(LANG)/text.stamp
endif
MAP      := $(IHX:.ihx=.map)

# ソース→コードバンクの対応は docs/MEMORY_MAP.md が唯一の定義。そこから banks.mk を作って読む
-include $(BANKSMK)

# --disable-warning 158: SDCC 4.6 は「定数 + 定数」が 127 を超えて u8 の引数に渡ると、
#   値は正しく渡すのに桁あふれ警告を出す（124+8 → 0x84 を確認済み）。誤検知なので止める
# --disable-warning 110: 「最適化で条件の流れを変えた」の通知。a ? 定数 : 定数 などで毎回出るだけ
CFLAGS   := -mz80 --std-c99 --sdcccall 1 --opt-code-size --disable-warning 158 --disable-warning 110 -Isrc $(LANGFLAG)
LDFLAGS  := -mz80 --no-std-crt0 --code-loc 0x4010 --data-loc 0xC000 \
            $(foreach n,$(CODE_BANKS),-Wl-b_BANK$(n)=0x$(shell printf %X $(n))6010) -Wl-b_HOT=$(HOT_ADDR)

CSRC     := $(wildcard src/*.c src/sys/*.c src/core/*.c src/ui/*.c)
ASRC     := $(filter-out src/sys/crt0.s,$(wildcard src/sys/*.s))
GENH     := src/data/cards.h src/data/rompages.h src/data/screens.h src/data/tables.h src/data/text_ids.h \
            src/data/art.h src/data/palette.h src/data/bgm_data.h src/data/ops_hist.h src/data/border.h
HDRS     := $(wildcard src/*.h src/*/*.h) $(GENH)
COBJ     := $(patsubst src/%.c,$(OBJ)/%.rel,$(CSRC))
AOBJ     := $(patsubst src/%.s,$(OBJ)/%.rel,$(ASRC)) $(OBJ)/far_stubs.rel
CRT0     := $(OBJ)/sys/crt0.rel
DATABIN  := $(wildcard $(B)/*.bin $(B)/*.dat)
DATASRC  := $(wildcard data/*.csv data/text/*.txt)

.PHONY: all test run check check-nodisk check-msx2 check-offline check-timeline play sim sim-ops clean

all: $(ROM) $(DSK)

# 1 回の実行で複数のファイルを作るものは、代表 1 つを本当の目標にして残りはそれに従わせる
# （macOS の make 3.81 は &: を知らない）
$(B)/data.stamp: tools/build_data.py tools/gen_stages.py $(DATASRC)
	@mkdir -p $(B)
	$(PYTHON) tools/build_data.py
	@touch $@
src/data/cards.h src/data/tables.h src/data/text_ids.h: $(B)/data.stamp
	@:

ARTSRC   := $(wildcard tools/art/*.py) tools/gen_art.py data/card_art.csv data/cards.csv
$(B)/art.stamp: $(ARTSRC)
	@mkdir -p $(B)
	$(PYTHON) tools/gen_art.py --preview
	@touch $@
src/data/art.h src/data/palette.h: $(B)/art.stamp
	@:

# 運営モードのグラフに重ねる史実の線（DECISIONS #100）。模型（PC でも ROM と同じコード）を回して作る
src/data/ops_hist.h: tests/sim_ops.c src/core/opsim.c src/core/opsim.h src/config.h tests/tables_pc.c $(B)/data.stamp
	@mkdir -p $(B)
	gcc -std=c99 -O2 -Wall -Wextra -Werror -Isrc -o $(B)/sim_ops tests/sim_ops.c src/core/*.c tests/tables_pc.c
	$(B)/sim_ops histh > $@

# 攻略スレの「正解」: イベントごとの終了の日のボーダー（DECISIONS #104）。ランキングの式（PC でも ROM と同じコード）で探す
src/data/border.h: tests/gen_border.c src/core/ranking.c src/core/ranking.h src/core/timeline.c src/config.h tests/tables_pc.c $(B)/data.stamp
	@mkdir -p $(B)
	gcc -std=c99 -O2 -Wall -Wextra -Werror -Isrc -o $(B)/gen_border tests/gen_border.c src/core/*.c tests/tables_pc.c
	$(B)/gen_border > $@

src/data/bgm_data.h: tools/mml.py $(wildcard data/bgm/*.mml)
	@mkdir -p $(B)
	$(PYTHON) tools/mml.py $@ data/bgm/*.mml
	@touch $@

$(BANKSMK): docs/MEMORY_MAP.md tools/link_rom.py
	$(PYTHON) tools/link_rom.py header src/data/rompages.h $(BANKSMK)
src/data/rompages.h: $(BANKSMK)
	@:

$(B)/far_stubs.s: $(BANKSMK) tools/gen_far.py $(CSRC)
	$(PYTHON) tools/gen_far.py $(BANKSMK) $(B)/far_stubs.s src/data/screens.h
src/data/screens.h: $(B)/far_stubs.s
	@:

$(OBJ)/%.rel: src/%.c $(HDRS) Makefile $(BANKSMK)
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS) $(if $(HOT_OF_$<),--codeseg HOT --constseg HOT,$(if $(BANK_OF_$<),--codeseg BANK$(BANK_OF_$<) --constseg BANK$(BANK_OF_$<))) -c -o $@ $<

$(OBJ)/%.rel: src/%.s
	@mkdir -p $(dir $@)
	$(AS) -g -o $@ $<

$(OBJ)/far_stubs.rel: $(B)/far_stubs.s
	@mkdir -p $(dir $@)
	$(AS) -g -o $@ $<

# crt0 を必ず先頭に置く（_HEADER が 0x4000、領域の並びも crt0 が決める）
$(IHX): $(CRT0) $(AOBJ) $(COBJ)
	$(CC) $(LDFLAGS) -o $@ $(CRT0) $(AOBJ) $(COBJ)

$(ROM): $(IHX) $(B)/data.stamp $(B)/art.stamp $(TEXTSTAMP) docs/MEMORY_MAP.md tools/link_rom.py tools/ram_used.py tools/check_banks.py
	$(PYTHON) tools/check_banks.py $(MAP) $(BANKSMK) $(OBJ)
	$(PYTHON) tools/link_rom.py rom $(IHX) $@ $(if $(TEXTSTAMP),--text-dir $(B)/$(LANG))
	@$(PYTHON) tools/ram_used.py $(MAP)

# ほかの言語の文字列のページ（番号は日本語と同じ。訳は data/lang/$(LANG).tsv）
$(B)/$(LANG)/text.stamp: $(B)/data.stamp data/lang/$(LANG).tsv tools/build_data.py
	@mkdir -p $(B)/$(LANG)
	$(PYTHON) tools/build_data.py --lang $(LANG)
	@touch $@

$(DSK): tools/mkblank_dsk.py
	@if [ ! -f $@ ]; then $(PYTHON) tools/mkblank_dsk.py $@; fi

# 自動試験（Tcl）が使う SaveData の欄の位置
$(B)/save_offsets.tcl: tests/save_offsets.c src/core/save.h src/config.h src/types.h
	@mkdir -p $(B)
	gcc -std=c99 -Isrc -o $(B)/save_offsets tests/save_offsets.c
	$(B)/save_offsets > $@

# ---- 経済シミュレーション（Phase3 の受け入れ: 課金しない人の SSR が終了時に 3〜8 枚） ----
sim: $(B)/data.stamp
	$(PYTHON) tools/sim_economy.py --csv $(B)/sim_economy.csv

# ---- 運営モードの模型（core/opsim.c）: 会議の選び方をすべて回す ----
sim-ops: $(B)/data.stamp
	gcc -std=c99 -O2 -Wall -Wextra -Werror -Isrc -o $(B)/sim_ops tests/sim_ops.c src/core/*.c tests/tables_pc.c
	$(B)/sim_ops all

# ---- PC 単体テスト ----
TESTS := $(wildcard tests/test_*.c)
test: $(B)/data.stamp src/data/ops_hist.h src/data/border.h
	@mkdir -p $(B)/tests
	@set -e; for t in $(TESTS); do \
	  n=$$(basename $$t .c); \
	  gcc -std=c99 -Wall -Wextra -Werror -Isrc -o $(B)/tests/$$n $$t src/core/*.c tests/tables_pc.c; \
	  $(B)/tests/$$n; \
	done

# ---- openMSX ----
run: all
	$(OPENMSX) $(if $(wildcard $(PLAY_SETTINGS)),-setting $(PLAY_SETTINGS)) -machine $(MACHINE) -carta $(ROM) -romtype ASCII8 -diska $(DSK)

# 後始末はこの ROM のパスで絞る（pkill -f openmsx は他プロジェクトを巻き込む）
KILL_MINE = for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done

check: all $(B)/save_offsets.tcl
	@rm -rf $(B)/run && mkdir -p $(B)/run
	@cp $(ROM) $(B)/run/TurboGuild.rom
	@cp $(DSK) $(B)/run/save.dsk
	@mkdir -p $(B) && $(OMSX_COPY)
	-OUT=$(abspath $(B))/run/check.txt SHOTDIR=$(abspath $(B))/run timeout 170 \
	  $(OPENMSX_T) -machine $(MACHINE) -carta $(abspath $(B))/run/TurboGuild.rom -romtype ASCII8 \
	  -diska $(abspath $(B))/run/save.dsk -script $(abspath openmsx/check.tcl) >/dev/null 2>&1
	@$(KILL_MINE)
	@cat $(B)/run/check.txt

check-nodisk: all $(B)/save_offsets.tcl
	@rm -rf $(B)/run3 && mkdir -p $(B)/run3
	@cp $(ROM) $(B)/run3/TurboGuild.rom
	@mkdir -p $(B) && $(OMSX_COPY)
	-NODISK=1 OUT=$(abspath $(B))/run3/check.txt SHOTDIR=$(abspath $(B))/run3 timeout 90 \
	  $(OPENMSX_T) -machine $(MACHINE) -carta $(abspath $(B))/run3/TurboGuild.rom -romtype ASCII8 \
	  -script $(abspath openmsx/check.tcl) >/dev/null 2>&1
	@for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run3" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done
	@cat $(B)/run3/check.txt

# Phase1 の受け入れ: 30 分（エミュレータ時間）自動で遊び、保存・リセット・読み込みを繰り返す
DURATION ?= 1800
play: all $(B)/save_offsets.tcl
	@rm -rf $(B)/run4 && mkdir -p $(B)/run4
	@cp $(ROM) $(B)/run4/TurboGuild.rom
	@$(PYTHON) tools/mkblank_dsk.py $(B)/run4/save.dsk >/dev/null
	@mkdir -p $(B) && $(OMSX_COPY)
	-OUT=$(abspath $(B))/run4/play.txt MAP=$(abspath $(MAP)) DURATION=$(DURATION) $(if $(TRACE),TRACE=1) timeout 1500 \
	  $(OPENMSX_T) -machine $(MACHINE) -carta $(abspath $(B))/run4/TurboGuild.rom -romtype ASCII8 \
	  -diska $(abspath $(B))/run4/save.dsk -script $(abspath openmsx/play.tcl) >/dev/null 2>&1
	@for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run4" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done
	@cat $(B)/run4/play.txt
	@tail -1 $(B)/run4/play.txt | grep -q "RESULT PASS"

# Phase3 の受け入れ: 1 週間放置して起動しても 3 秒以内にマイページへ
check-offline: all $(B)/save_offsets.tcl
	@rm -rf $(B)/run5 && mkdir -p $(B)/run5
	@cp $(ROM) $(B)/run5/TurboGuild.rom
	@$(PYTHON) tools/mkblank_dsk.py $(B)/run5/save.dsk >/dev/null
	@mkdir -p $(B) && $(OMSX_COPY)
	-OUT=$(abspath $(B))/run5/offline.txt MAP=$(abspath $(MAP)) timeout 400 \
	  $(OPENMSX_T) -machine $(MACHINE) -carta $(abspath $(B))/run5/TurboGuild.rom -romtype ASCII8 \
	  -diska $(abspath $(B))/run5/save.dsk -script $(abspath openmsx/offline.tcl) >/dev/null 2>&1
	@for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run5" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done
	@cat $(B)/run5/offline.txt
	@tail -1 $(B)/run5/offline.txt | grep -q "RESULT PASS"

# Phase3: 運営年表をサービス終了まで通す（日付を進めながらマイページに入り直す）
check-timeline: all $(B)/save_offsets.tcl
	@rm -rf $(B)/run6 && mkdir -p $(B)/run6
	@cp $(ROM) $(B)/run6/TurboGuild.rom
	@$(PYTHON) tools/mkblank_dsk.py $(B)/run6/save.dsk >/dev/null
	@mkdir -p $(B) && $(OMSX_COPY)
	-OUT=$(abspath $(B))/run6/timeline.txt MAP=$(abspath $(MAP)) SHOTDIR=$(abspath $(B))/run6 timeout 1000 \
	  $(OPENMSX_T) -machine $(MACHINE) -carta $(abspath $(B))/run6/TurboGuild.rom -romtype ASCII8 \
	  -diska $(abspath $(B))/run6/save.dsk -script $(abspath openmsx/timeline.tcl) >/dev/null 2>&1
	@for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run6" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done
	@cat $(B)/run6/timeline.txt
	@tail -1 $(B)/run6/timeline.txt | grep -q "RESULT PASS"

check-msx2: all
	@rm -rf $(B)/run2 && mkdir -p $(B)/run2
	@cp $(ROM) $(B)/run2/TurboGuild.rom
	@mkdir -p $(B) && $(OMSX_COPY)
	-OUT=$(abspath $(B))/run2/check.txt SHOTDIR=$(abspath $(B))/run2 timeout 60 \
	  $(OPENMSX_T) -machine $(MACHINE_MSX2) -carta $(abspath $(B))/run2/TurboGuild.rom -romtype ASCII8 \
	  -script $(abspath openmsx/check_msx2.tcl) >/dev/null 2>&1
	@for p in `ps -eo pid,args | grep "[o]penmsx" | grep -F "$(abspath $(B))/run2" | awk '{print $$1}'`; do kill -9 $$p 2>/dev/null || true; done
	@cat $(B)/run2/check.txt

clean:
	rm -rf $(B) bin/TurboGuild*.rom src/data/*.h
