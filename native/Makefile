LUAFLOAT ?= -DPSP_LUA_FLOAT
OPT ?= -O2
GAME ?=
FPU_TRAPS ?=
TARGET = BALATRO
ifeq ($(GAME),balatro)
GAME_OBJS = src/balatro/balatro.o src/balatro/moveable.o src/balatro/uiwalk.o src/balatro/reduce.o src/balatro/pack.o
GAME_FLAGS = -DGAME_BALATRO
endif
ifeq ($(FPU_TRAPS),1)
FPU_FLAGS = -DKEEP_FPU_TRAPS
endif
LUADIR = third_party/lua-5.1.5/src
LUA_SRCS = lapi lcode ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio lauxlib lbaselib ldblib liolib lmathlib loslib ltablib lstrlib loadlib linit
OBJS = src/main.o src/engine.o src/audio.o src/mix.o src/hash.o src/filejob.o src/sprite.o src/shapes.o src/particles.o src/zip.o src/text.o src/pixels.o src/noise.o src/mathobj.o src/gstate.o src/lbit.o src/numstr.o src/luaalloc.o src/idlegc.o $(GAME_OBJS) $(addprefix $(LUADIR)/,$(addsuffix .o,$(LUA_SRCS)))

INCDIR = $(LUADIR)
CFLAGS = $(OPT) -G0 -Wall -DLUA_ANSI $(LUAFLOAT) $(GAME_FLAGS) $(FPU_FLAGS)
CXXFLAGS = $(CFLAGS)
ASFLAGS = $(CFLAGS)
LIBDIR =
LIBS = -lpspgu -lpspge -lpspdisplay -lpspctrl -lpsppower -lpspaudiocodec -lpspaudio -lpsprtc -lpspvram -lpspmath -lz -lm
LDFLAGS =

BUILD_PRX = 1
PSP_LARGE_MEMORY = 1
EXTRA_TARGETS = EBOOT.PBP
PSP_EBOOT_TITLE = Balatro

PSPSDK = $(shell psp-config --pspsdk-path)
include $(PSPSDK)/lib/build.mak

# native_log.txt names the build. lovepsp.lua writes the header; a bare make gets a placeholder.
$(shell [ -f src/build_id.h ] || echo '\#define BUILD_ID "unnamed"' > src/build_id.h)
src/main.o: src/build_id.h
