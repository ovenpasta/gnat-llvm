# number of processors
PROCS=0

RM=rm -f
RMDIR=rm -rf
MV=mv -f
MKDIR=mkdir -p
CHMOD=chmod
AR=ar q
LN_S=ln -sf
CP_DIR=cp -pr

GNATMAKE=gnatmake

GPROPT=-XBuild=Production

GNAT_SRC=$(pwd)/gnat_src
ADAINCLUDE=lib/rts-llvm/adainclude
ADALIB=lib/rts-llvm/adalib

pwd:=$(shell pwd)

LLVM_CONFIG ?= llvm-config

# If llvm-config belongs to an installation of LLVM, then its include directory
# is going to contain everything we need. Otherwise, if llvm-config belongs to a
# _build tree_, we need to add an extra directory because the Clang headers
# won't be in `llvm-config --includedir`.
CLANG_CXXFLAGS :=
CLANG_INCLUDE_DIR := $(abspath $(shell $(LLVM_CONFIG) --includedir)/../../clang/include)

ifneq ($(wildcard $(CLANG_INCLUDE_DIR)/.),)
  CLANG_CXXFLAGS := -isystem$(CLANG_INCLUDE_DIR) -isystem$(abspath $(shell $(LLVM_CONFIG) --obj-root)/tools/clang/include)
endif

LDFLAGS=$(shell $(LLVM_CONFIG) --libs all --ldflags --system-libs)
CXXFLAGS=
# The headers of LLVM and Clang are included as system headers, so that their
# warnings do not stop a Debug build, which uses -Werror for our own code.
# Also, we filter out "-stdlib=..." because GCC doesn't understand it.
LLVM_CXXFLAGS=$(filter-out -stdlib=%,$(patsubst -I%,-isystem%,$(shell $(LLVM_CONFIG) --cxxflags)))
ALL_CXXFLAGS=$(LLVM_CXXFLAGS) $(CXXFLAGS) $(CLANG_CXXFLAGS) -I.
LLVM_INCLUDE_DIR=$(shell $(LLVM_CONFIG) --includedir)
LLVM_VERSION=$(shell $(LLVM_CONFIG) --version | cut -d. -f1)

CLANG_LINK_LIB ?= clangBasic

GCC_BASE_VER := $(shell cat gcc/gcc/BASE-VER 2>/dev/null || echo unknown)
GCC_DEV_PHASE := $(shell cat gcc/gcc/DEV-PHASE 2>/dev/null)
ifeq ($(GCC_DEV_PHASE),)
  GNAT_VERSION_STRING := $(GCC_BASE_VER)
else
  GNAT_VERSION_STRING := $(GCC_BASE_VER) ($(GCC_DEV_PHASE))
endif

GPRBUILD=gprbuild -v -XLLVM_Version=$(LLVM_VERSION) -XClang_Link_Lib=$(CLANG_LINK_LIB) -x

# The compiler for our C++ sources. It has to use the C++ library that LLVM
# was built with.
LLVM_CXX=g++

ifeq ($(shell uname -s),Darwin)
  # On macOS, LLVM is built with Clang and libc++, the system's C++ library:
  # compile our C++ sources with Clang too. GCC still links the compiler, for
  # the Ada part, and must then not add its own libstdc++.
  LLVM_CXX=clang++
  GPRBUILD+=-XCXX_Compiler=clang++
  LDFLAGS+=-nostdlib++ -lc++
endif

ifeq ($(OS),Windows_NT)
  LN_S=cp -p
  LDFLAGS+=-Wl,--stack=0x2000000
  EXEEXT=.exe
  SOEXT=.dll
else
  # In order to enable pass plugins, the compiler binary needs to reexport LLVM
  # symbols to shared objects. We achieve this by building with -rdynamic (which
  # is equivalent to -Wl,--export-dynamic), just like Clang.
  LDFLAGS+=-rdynamic
  EXEEXT=
  SOEXT=.so
endif

compare=cmp --ignore-initial=16

clang_path=$(dir $(shell which clang))

.PHONY: all setup force clean

all: setup build gnatlib

LOCAL_RT_FILES=../link.c s-pehage.adb s-pehage.ads s-rident.ads s-utf_32.adb \
  s-utf_32.ads \
  gnat.ads g-byorma.adb g-casuti.adb g-casuti.ads g-comlin.adb g-comlin.ads \
  g-ctrl_c.adb g-ctrl_c.ads g-dirope.adb g-dynhta.adb g-dynhta.ads \
  g-graphs.adb g-graphs.ads g-hesora.adb g-htable.adb g-io.adb g-io_aux.adb \
  g-io_aux.ads g-lists.adb g-lists.ads g-os_lib.adb g-os_lib.ads \
  g-regexp.ads g-sets.adb g-sets.ads g-spchge.adb g-speche.adb g-string.ads \
  g-u3spch.adb

GEN_IL_FILES = nmake.adb nmake.ads \
  seinfo.ads sinfo-nodes.ads sinfo-nodes.adb \
  einfo-entities.ads einfo-entities.adb

target := $(shell gcc -dumpmachine)
llvm_target := $(shell clang -dumpmachine)
target_clang := $(shell which $(target)-clang)

setup:
	$(MKDIR) obj obj-tools/libgnat bin gnat_src/vast
	for f in `cd $(GNAT_SRC); ls gen_il*.ad? xutil.ad? *-tmpl xoscons.adb xsnamest.adb`; \
	do \
	  cp -p $(GNAT_SRC)/$$f obj-tools; \
	done
	cd obj-tools && $(GNATMAKE) -q -j0 xoscons xsnamest && ./xsnamest && \
	$(MV) snames.ns ../obj/snames.ads && $(MV) snames.nb ../obj/snames.adb && \
	$(GNATMAKE) -g -q -j0 gen_il-main.adb -I../obj -Ilibgnat && ./gen_il-main && \
	$(MV) $(GEN_IL_FILES) ../obj
	for f in $(LOCAL_RT_FILES); do \
	  $(LN_S) $(GNAT_SRC)/libgnat/$$f obj; \
	done
	./check_for_LLVM_aliasing_bug.sh "$(LLVM_CONFIG)"
	CXX="$(LLVM_CXX)" ./check_for_llvm_apis.sh "$(LLVM_CONFIG)" "$(LLVM_CXXFLAGS)"
	./configure_default_target.sh "$(llvm_target)" \
	  "$(shell $(LLVM_CONFIG) --version)"

build: setup force
	+$(GPRBUILD) -Pgnat_llvm -j$(PROCS) \
	  -largs $(LDFLAGS) -cargs:c++ $(ALL_CXXFLAGS) \
	  -cargs:c -DGNAT_VERSION_STRING='"$(GNAT_VERSION_STRING)"' -margs
	+$(GPRBUILD) -Ptools -j$(PROCS)

build-uninit: setup force
	+$(GPRBUILD) -XBuild=Uninitialized -Pgnat_llvm -j$(PROCS) \
	  -largs $(LDFLAGS) -cargs:c++ $(ALL_CXXFLAGS) \
	  -cargs:c -DGNAT_VERSION_STRING='"$(GNAT_VERSION_STRING)"' -margs
	+$(GPRBUILD) -Ptools -j$(PROCS)

build-opt: setup force
	+$(GPRBUILD) $(GPROPT) -Pgnat_llvm -j$(PROCS) \
	  -largs $(LDFLAGS) -cargs:c++ $(ALL_CXXFLAGS) \
	  -cargs:c -DGNAT_VERSION_STRING='"$(GNAT_VERSION_STRING)"' -margs
	+$(GPRBUILD) $(GPROPT) -Ptools -j$(PROCS)

# Target for building with coverage instrumentation.
build-cov: setup force
	$(RMDIR) obj/cov bin/cov
	gnatcov instrument -Pgnat_llvm --subdirs=cov --level=stmt --dump-trigger=atexit
	gnatcov instrument -Ptools --subdirs=cov --level=stmt --dump-trigger=atexit
	+$(GPRBUILD) -Pgnat_llvm -j$(PROCS) -O \
	  --subdirs=cov --src-subdirs=gnatcov-instr \
	  --implicit-with=$(pwd)/../gnatcov_rts-build/install/share/gpr/gnatcov_rts_full.gpr \
	  -largs $(LDFLAGS) -cargs:c++ $(ALL_CXXFLAGS)
	+$(GPRBUILD) -Ptools -j$(PROCS) -O \
	  --subdirs=cov --src-subdirs=gnatcov-instr \
	  --implicit-with=$(pwd)/../gnatcov_rts-build/install/share/gpr/gnatcov_rts_full.gpr \
	  -largs $(LDFLAGS)

cov-info:
	gnatcov coverage -Pgnat_llvm --level=stmt --save-checkpoint=acats.ckpt \
	  --subdirs=cov @$(pwd)/../acats/acats/gnat.traces
	gnatcov coverage -Pgnat_llvm --level=stmt \
	  --save-checkpoint=fixedbugs.ckpt \
	  --subdirs=cov @$(pwd)/../fixedbugs/gnat.traces
	gnatcov coverage --level=stmt --annotate=dhtml \
	  --checkpoint=acats.ckpt --checkpoint=fixedbugs.ckpt \
	  --output-dir=dhtml-report

# Bootstrap targets

# We want to use Clang for C and C++ compilation during bootstrap. However,
# since our LLVM libraries expect libstdc++ at the moment, we tell Clang to use
# our GCC's C++ runtime. Providing the path explicitly is important because
# otherwise Clang falls back to the system installation of GCC, if any; this
# can lead to crashes on some Linux distributions.

CXX_PREFIX=$(shell dirname $(dir $(shell which gcc)))
BOOT_DIRS=obj obj-tools bin lib
GCC_TOOLCHAIN=--gcc-toolchain="$(CXX_PREFIX)" --stdlib=libstdc++
BOOTSTRAP_GPRBUILD=$(GPRBUILD) -cargs:c++ $(GCC_TOOLCHAIN) -largs $(GCC_TOOLCHAIN) -margs

stage1:
	$(MAKE) build-opt gnatlib-automated
	$(RMDIR) stage1
	$(MKDIR) stage1
	$(MV) $(BOOT_DIRS) stage1

stage2: stage1
	PATH=$(clang_path):$(pwd)/stage1/bin:$$PATH $(MAKE) CXX_PREFIX=$(CXX_PREFIX) GNATMAKE=$(pwd)/stage1/bin/llvm-gnatmake GPRBUILD="$(BOOTSTRAP_GPRBUILD)" build-opt gnatlib-automated
	$(RMDIR) stage2
	$(MKDIR) stage2
	$(MV) $(BOOT_DIRS) stage2

stage3: stage2
	PATH=$(clang_path):$(pwd)/stage2/bin:$$PATH $(MAKE) CXX_PREFIX=$(CXX_PREFIX) GNATMAKE=$(pwd)/stage2/bin/llvm-gnatmake GPRBUILD="$(BOOTSTRAP_GPRBUILD)" build-opt gnatlib-automated
	@echo "Comparing stage2 and stage3 objects"
	$(MAKE) bootstrap-compare

bootstrap: stage3

unbootstrap:
	rm -rf $(BOOT_DIRS)
	mv stage1/* .
	rm -rf stage[12]

.PHONY: bootstrap-compare

bootstrap-compare:
	@rm -rf bootstrap-compare
	@mkdir -p bootstrap-compare
	@for f in `cd stage2/obj && echo *.o`; do \
	  objcopy --strip-debug stage2/obj/$$f bootstrap-compare/stage2-$$f; \
	  objcopy --strip-debug obj/$$f bootstrap-compare/stage3-$$f; \
	  $(compare) bootstrap-compare/stage?-$$f || exit 1; \
	done
	@rm -rf bootstrap-compare
	@echo "Comparison successful."

force:

clean:
	$(RMDIR) obj obj-tools lib libexec stage1 stage2 bootstrap-compare

# Full runtime

# Note some of these target(.*) variables are used in gnat_src's Makefiles.
# Renaming them will lead to runtime compilation errors.

target_list=$(filter-out gnu,$(subst -, ,$(target)))
target_cpu=$(word 1,$(target_list))

ifeq ($(words $(target_list)),2)
  target_vendor=
  target_os=$(word 2,$(target_list))
else ifneq ($(findstring -linux-android,$(target)),)
  # Android triples have no vendor, and Makefile.rtl wants the whole
  # linux-android or linux-androideabi as the OS, as GCC's configure has it.
  target_vendor=
  target_os=$(patsubst $(target_cpu)-%,%,$(target))
else
  target_vendor=$(word 2,$(target_list))
  target_os=$(word 3,$(target_list))
endif

RTSBASE=rts-native
RTS=$(pwd)/lib/gnat-llvm/$(llvm_target)/$(RTSBASE)
RTSDIR=$(RTS)/adainclude
RTSLIB=$(RTS)/adalib
RTSOBJ=$(RTS)/obj-static

LIBEXEC_DIR := $(pwd)/libexec/gnat-llvm/$(llvm_target)

RTS_TRIPLE=
RTS_GPRFLAGS=

ADAFLAGS=-gnatpg
CFLAGS=-O2
EXTRALIBFLAGS=
LIBRARY_KIND=static

# used in Makefile.rtl
ADAC=$(pwd)/bin/llvm-gcc

# GNAT-LLVM does not support the Ada/C++ interop path used by raise-gcc.c.
# Force the runtime build to use its non-C++-interop configuration.
EXTRALIBFLAGS += -DGXX_EH_INTEROP=0

# Clang needs the switch "-fno-integrated-as" when processing s-oscons-tmplt.i
# below because the inline assembly in it isn't real target assembly. Without
# the switch, Clang would complain that its integrated assembler can't make
# sense of the pseudo assembly instructions.

ifdef CROSSGCC
  OSCONS_CC=$(CROSSGCC)
  OSCONS_SWITCHES=
else ifneq ($(target_clang),)
  OSCONS_CC=$(target_clang)
  OSCONS_SWITCHES=-fno-integrated-as
else
  OSCONS_CC=clang
  OSCONS_SWITCHES=-fno-integrated-as
endif

OSCONS_CPP=$(OSCONS_CC) -E -C -DTARGET=\"$(target)\" -iquote $(GNAT_SRC) \
  $(GNAT_SRC)/s-oscons-tmplt.c > s-oscons-tmplt.i
OSCONS_EXTRACT=$(OSCONS_CC) -S $(OSCONS_SWITCHES) s-oscons-tmplt.i

objext=.o

include $(GNAT_SRC)/Makefile.rtl

automated: build-opt
ifeq ($(strip $(filter-out vxworks7r2,$(target_os))),)
	$(MAKE) gnatlib-automated RTSSWITCH=--RTS:C=kernel RTSBASE=rts-kernel THREAD_KIND=kernel-smp
	$(MAKE) gnatlib-automated RTSSWITCH=--RTS:C=rtp RTSBASE=rts-rtp THREAD_KIND=rtp-smp
else ifeq ($(strip $(filter-out linux,$(target_os))),)
	$(RMDIR) $(RTS)
	$(MAKE) quicklib LIBRARY_KIND=static-pic LN_S="cp -p"
	$(MV) $(RTSLIB)/libgnat_pic.a .
	$(MV) $(RTSLIB)/libgnarl_pic.a .
	$(RMDIR) $(RTS)
	$(MAKE) quicklib LIBRARY_KIND=dynamic GPRBUILD="$(GPRBUILD) --gpr=2" LN_S="cp -p"
	$(MV) $(RTSLIB)/libgna*$(SOEXT) .
	$(MAKE) gnatlib-automated
	$(MV) libgnat_pic.a $(RTSLIB)
	$(MV) libgnarl_pic.a $(RTSLIB)
	$(MV) libgna*$(SOEXT) $(RTSLIB)
# On Windows, we always build position-independent code. This means that the
# static runtime is valid for use in DLLs (i.e., encapsulated SALs), so that we
# don't need to build a separate libgnat_pic.a. The GPR tools automatically
# pick libgnat.a if libgnat_pic.a doesn't exist, but let's be on the safe side
# and create a copy, just like GCC does.
else ifeq ($(strip $(filter-out mingw32,$(target_os))),)
	$(MAKE) quicklib LIBRARY_KIND=dynamic GPRBUILD="$(GPRBUILD) --gpr=2" LN_S="cp -p"
	$(MV) $(RTSLIB)/libgna*$(SOEXT) .
	$(MAKE) gnatlib-automated
	cp -p $(RTSLIB)/libgnat.a $(RTSLIB)/libgnat_pic.a
	cp -p $(RTSLIB)/libgnarl.a $(RTSLIB)/libgnarl_pic.a
	$(MV) libgna*$(SOEXT) $(RTSLIB)
else
	$(MAKE) gnatlib-automated
endif

gnatlib: build
	$(RMDIR) $(RTS)
	$(MAKE) CFLAGS="$(CFLAGS) -g" EXTRALIBFLAGS="$(EXTRALIBFLAGS)" LN_S="cp -p" quicklib

gnatlib-automated: build-opt
	$(RMDIR) $(RTS)
	$(MAKE) CFLAGS="$(CFLAGS)" \
	  EXTRALIBFLAGS="$(EXTRALIBFLAGS)" \
	  RTSSWITCH="$(RTSSWITCH)" \
	  LN_S="cp -p" quicklib
	$(RMDIR) $(RTSOBJ)

gnatlib-symcc-automated: setup
	$(RMDIR) $(RTS)
	$(MAKE) \
	  CFLAGS="-fpass-plugin=libsymcc.so $(CFLAGS)" \
	  EXTRALIBFLAGS="$(EXTRALIBFLAGS)" \
	  LN_S="cp -p" \
	  quicklib
	$(RMDIR) $(RTSOBJ)

gnatlib-shared:
	$(MAKE) CFLAGS="$(CFLAGS)" EXTRALIBFLAGS="$(EXTRALIBFLAGS)" \
	  LIBRARY_KIND=dynamic gnatlib

gnatlib-bc:
	+PATH=$(pwd)/bin:$(clang_path):$$PATH \
	$(GPRBUILD) -c --subdirs=bc -j$(PROCS) \
	  -P$(RTSDIR)/libada \
	  -XCFLAGS="$(CFLAGS) -I../../adainclude -I../../include -emit-llvm"
	@echo "creating libgnat.bc"
	@cd $(RTSOBJ)/bc && llvm-link $(subst .o,.bc,$(GNATRTL_NONTASKING_OBJS) $(LIBGNAT_OBJS)) -o=libgnat.bc-tmp
	@echo "creating libgnarl.bc under $(RTSOBJ)/bc"
	@cd $(RTSOBJ)/bc && llvm-link $(subst .o,.bc,$(GNATRTL_TASKING_OBJS)) -o=libgnarl.bc-tmp
	@cd $(RTSOBJ)/bc && $(RM) *.bc && $(MV) libgnat.bc-tmp libgnat.bc && $(MV) libgnarl.bc-tmp libgnarl.bc

# Clang 16 complains about a missing function declaration in raise-gcc.c
# (eng/toolchain/gnat-llvm#5). Until we have a proper fix, disable the warning
# when building the runtime.
#
# The gprconfig knowledge base of FSF gprbuild (as used by Alire) only finds
# the GNAT_LLVM native runtime at lib/rts-native, and otherwise falls back to
# a native GNAT for the runtime build, so provide that location as a link.
#
# A cross runtime (see "android" below) sets RTS_TRIPLE, the triple to
# compile it for, and RTS_GPRFLAGS, a --config for gprbuild; it gets no
# lib/$(RTSBASE) link.
quicklib: $(RTSDIR) $(LIBEXEC_DIR)
ifeq ($(RTS_TRIPLE),)
	ln -sfn gnat-llvm/$(llvm_target)/$(RTSBASE) $(pwd)/lib/$(RTSBASE)
endif
	+PATH=$(pwd)/bin:$(clang_path):$$PATH \
	$(GPRBUILD) -p --target=$(target) $(RTS_GPRFLAGS) $(RTSSWITCH) -j$(PROCS) -P$(RTSDIR)/libada \
	  -XCFLAGS="$(CFLAGS) -I$(LLVM_INCLUDE_DIR)" \
	  -XEXTRALIBFLAGS="$(EXTRALIBFLAGS)" \
	  -XLIBRARY_KIND=$(LIBRARY_KIND) -XLIBRARY_VERSION=$(LIBRARY_VERSION) \
	  -cargs:c -Wno-implicit-function-declaration -margs
	cd $(RTSLIB) && $(CHMOD) a-wx *.ali
	$(MKDIR) $(RTSOBJ)
	printf 'procedure Gnatllvm_Target_Info is begin null; end Gnatllvm_Target_Info;\n' \
	  > $(RTSOBJ)/gnatllvm_target_info.adb
	cd $(RTSOBJ) && PATH=$(pwd)/bin:$(clang_path):$$PATH \
	$(ADAC) -c $(if $(RTS_TRIPLE),--target=$(RTS_TRIPLE) --RTS=$(RTS)) \
	  -gnatet=$(RTS)/target.atp gnatllvm_target_info.adb
	$(RM) $(RTSOBJ)/gnatllvm_target_info.adb \
	  $(RTSOBJ)/gnatllvm_target_info.ali $(RTSOBJ)/gnatllvm_target_info.o
	echo "adainclude" > $(RTS)/ada_source_path
	echo "adalib" > $(RTS)/ada_object_path

$(RTSDIR):
	$(RMDIR) $(RTS)
	$(MKDIR) $(RTSLIB)
	$(MAKE) setup-rts
	$(CP_DIR) include $(RTS)
	cd $(RTSLIB) && $(OSCONS_CPP) && $(OSCONS_EXTRACT) && \
	  $(pwd)/obj-tools/xoscons s-oscons && \
	  $(MV) s-oscons.ads $(RTSDIR) && $(MV) s-oscons.h $(RTSDIR) && \
	  $(RM) s-oscons-tmplt.*
	sed -f $(pwd)/xsintnam.sed $(RTSDIR)/a-intnam.ads > $(RTSDIR)/s-intnam.ads
	if grep -qFe cfsetxspeed.c $(RTSDIR)/libgnat.lst; then \
	  $(OSCONS_CC) -no-pie $(GNAT_SRC)/cfsetxspeed-symbol-probe.c -o cfsetxspeed-symbol-probe && \
	  cp $(GNAT_SRC)/cfsetxspeed-tmplt.c $(RTSDIR)/cfsetxspeed.c && \
	  bash $(GNAT_SRC)/cfsetxspeed.sh cfsetxspeed-symbol-probe $(RTSDIR)/cfsetxspeed.c llvm-nm; \
	fi
# Name Clang as the C compiler of the macOS runtime: raise-gcc.c does not
# compile with GCC there, because unwind.h and include/unwind-pe.h disagree on
# a type. gprbuild would take GNAT's gcc if there is one, as it does not see
# that Clang's arm64-apple-darwin is GNAT's aarch64-apple-darwin, and since
# version 26 it never takes Clang for macOS.
ifneq ($(findstring darwin,$(target_os)),)
	for p in libgnat libgnarl; do \
	  sed 's/^   package Compiler is$$/& for Driver ("C") use "clang";/' \
	    $(RTSDIR)/$$p.gpr > $(RTSDIR)/$$p.gpr.tmp && \
	  grep -q 'use "clang"' $(RTSDIR)/$$p.gpr.tmp && \
	  $(MV) $(RTSDIR)/$$p.gpr.tmp $(RTSDIR)/$$p.gpr || exit 1; \
	done
endif

# llvm-gcc normally links with the Clang binary found on the PATH. If a
# different binary is needed (such as with our target-specific Clang binaries),
# we need to create a symlink for llvm-gcc.
$(LIBEXEC_DIR):
ifneq ($(target_clang),)
	$(MKDIR) "$(LIBEXEC_DIR)/bin"
	$(LN_S) "$(target_clang)" $(LIBEXEC_DIR)/bin/llvm-helper$(EXEEXT)
	$(LN_S) "`dirname $(target_clang)`/ld.lld$(EXEEXT)" $(LIBEXEC_DIR)/bin/ld.lld$(EXEEXT)
	$(CP_DIR) "`dirname $(target_clang)`/../lib" $(LIBEXEC_DIR)
	if [ -d "`dirname $(target_clang)`/../$(llvm_target)" ] ; then \
	  $(CP_DIR) "`dirname $(target_clang)`/../$(llvm_target)" $(LIBEXEC_DIR); \
	fi
endif

# ZFP runtime

COMMON_ZFP_SRCS= \
ada.ads a-assert.adb a-assert.ads a-unccon.ads a-uncdea.ads \
interfac.ads s-stoele.adb s-stoele.ads s-unstyp.ads

ZFPINCLUDE=lib/gnat-llvm/$(llvm_target)/rts-zfp/adainclude
ZFPLIB=lib/gnat-llvm/$(llvm_target)/rts-zfp/adalib

zfp-build:
	$(RMDIR) $(ZFPINCLUDE) $(ZFPLIB)
	$(MKDIR) $(ZFPINCLUDE) $(ZFPLIB)
	for f in $(COMMON_ZFP_SRCS); do \
	  cp -p $(GNAT_SRC)/libgnat/$$f $(ZFPINCLUDE); \
	done
	cp -p zfp/*.* $(ZFPINCLUDE)
	+PATH=$(pwd)/bin:$(clang_path):$$PATH \
	$(GPRBUILD) -p --target=$(target) -j$(PROCS) -P$(ZFPINCLUDE)/zfp \
	  -XCFLAGS="$(CFLAGS)" \
	  -XEXTRALIBFLAGS="$(EXTRALIBFLAGS)" \
	  -XLIBRARY_KIND=$(LIBRARY_KIND) \
	  -XADAFLAGS=$(ADAFLAGS)
	cd $(ZFPLIB) && $(CHMOD) a-wx *.ali

zfp: build
	$(MAKE) CFLAGS="$(CFLAGS) -g" EXTRALIBFLAGS="$(EXTRALIBFLAGS)" zfp-build

zfp-opt: build-opt
	$(MAKE) CFLAGS="$(CFLAGS)" EXTRALIBFLAGS="$(EXTRALIBFLAGS)" zfp-build

# Android runtime (ANDROID.md): a full runtime, tasking included,
# in lib/gnat-llvm/<arch>-linux-android(eabi)/rts-android, with static,
# static-pic and shared libraries, built for API level ANDROID_API (the
# minimum it supports; programs may link for a higher one). It is a cross
# runtime made by quicklib, in a sub-make whose target variables describe
# Android and never the host: the native runtime is untouched.
#
#   make android [ANDROID_ABI=arm64-v8a|armeabi-v7a|x86_64] [ANDROID_API=29]
#                [ANDROID_NDK=$HOME/android/ndk]
#
# Then, with bin/ on the PATH:
#   gprbuild --config=<rts>/android.cgpr -Phello
#   llvm-gnatmake --RTS=<rts> hello.adb -cargs --target=<triple> \
#     -largs --target=<triple>
# where <triple> is e.g. aarch64-linux-android29.

ANDROID_NDK ?= $(HOME)/android/ndk
export ANDROID_NDK
ANDROID_API ?= 29
ANDROID_ABI ?= arm64-v8a
ANDROID_RTSBASE ?= rts-android
ANDROID_CFLAGS ?= -O2 -g

android_ndk_bin = $(firstword \
  $(wildcard $(ANDROID_NDK)/toolchains/llvm/prebuilt/$(shell uname -s | tr A-Z a-z)-x86_64/bin) \
  $(wildcard $(ANDROID_NDK)/toolchains/llvm/prebuilt/*/bin))

ifeq ($(ANDROID_ABI),arm64-v8a)
  android_target=aarch64-linux-android
else ifeq ($(ANDROID_ABI),armeabi-v7a)
  android_target=armv7a-linux-androideabi
else ifeq ($(ANDROID_ABI),x86_64)
  android_target=x86_64-linux-android
endif

android_triple=$(android_target)$(ANDROID_API)
android_rts=$(pwd)/lib/gnat-llvm/$(android_target)/$(ANDROID_RTSBASE)
android_libexec=$(pwd)/libexec/gnat-llvm
android_stash=$(android_rts).tmp
android_cc=$(android_ndk_bin)/clang --target=$(android_triple)
android_tools=llvm-helper llvm-ar llvm-ranlib llvm-nm llvm-strip gprbind gprlib

# The sub-make's target variables. The link helper is android/tool.sh, which
# runs the clang of the NDK in ANDROID_NDK, as the runtime's android.cgpr
# does; llvm-gcc passes it the --target, and the clang finds its sysroot and
# libraries by its own location, so none of them needs copying. s-oscons is
# processed by the NDK's clang for the triple, with -fno-integrated-as as
# for any clang (see OSCONS_SWITCHES above); CROSSGCC is for a GCC. The ARM
# sigtramp-android.c includes <sigtramp-android-asm.h>, from adainclude.
android_vars = \
  target=$(android_target) llvm_target=$(android_target) target_clang= \
  RTSBASE=$(ANDROID_RTSBASE) RTS_TRIPLE=$(android_triple) \
  RTS_GPRFLAGS=--config=$(android_stash)/build.cgpr \
  OSCONS_CC="$(android_cc)" OSCONS_SWITCHES=-fno-integrated-as \
  CFLAGS="$(ANDROID_CFLAGS)" \
  EXTRALIBFLAGS="$(EXTRALIBFLAGS) -I$(android_rts)/adainclude"

.PHONY: android android-rts

android: build
	$(MAKE) $(android_vars) android-rts

android-rts:
ifeq ($(android_target),)
	$(error ANDROID_ABI=$(ANDROID_ABI): use arm64-v8a, armeabi-v7a or x86_64)
endif
	@test -x "$(android_ndk_bin)/clang" || \
	  { echo "no NDK clang in $(ANDROID_NDK) (set ANDROID_NDK)"; exit 1; }
	$(RMDIR) $(android_libexec)/$(android_target)
	$(MKDIR) $(android_libexec)/android $(android_libexec)/$(android_target)/bin
	cp -p android/tool.sh $(android_libexec)/android/tool
	for t in $(android_tools); do \
	  ln -s ../../android/tool $(android_libexec)/$(android_target)/bin/$$t \
	    || exit 1; \
	done
	$(RMDIR) $(RTS) $(android_stash)
	$(MKDIR) $(android_stash)
	sed -e 's|@TARGET@|$(android_target)|g' \
	    -e 's|@API@|$(ANDROID_API)|g' \
	    -e 's|@GNAT_VERSION@|$(LIB_VERSION)|g' \
	    android/android.cgpr.in > $(android_stash)/android.cgpr
	# To build the runtime, one that isn't next to it: quicklib deletes RTS
	sed -e "s|Default'Project_Dir|\"$(RTS)/\"|" \
	    $(android_stash)/android.cgpr > $(android_stash)/build.cgpr
	$(MAKE) quicklib LIBRARY_KIND=static-pic LN_S="cp -p"
	# FSF gprbuild names the static-pic libraries lib<name>.a
	for l in gnat gnarl; do \
	  if [ -f $(RTSLIB)/lib$${l}_pic.a ]; then \
	    $(MV) $(RTSLIB)/lib$${l}_pic.a $(android_stash) || exit 1; \
	  else \
	    $(MV) $(RTSLIB)/lib$$l.a $(android_stash)/lib$${l}_pic.a || exit 1; \
	  fi; \
	done
	# The shared libraries are linked from the PIC ones, as GCC does it
	# (gnatlib-shared-dual): libgna*-NN.so, with that soname, and libgna*.so
	# links. gprbuild can't give the runtime projects a soname, and its
	# gprlib would link libgnat.so with -lgnat-<Toolchain_Version>.
	cd $(android_stash) && \
	  $(android_cc) -shared -Wl,--no-undefined \
	    -Wl,-soname,libgnat-$(LIB_VERSION).so -o libgnat-$(LIB_VERSION).so \
	    -Wl,-Map,libgnat-$(LIB_VERSION).so.map \
	    -Wl,--whole-archive libgnat_pic.a -Wl,--no-whole-archive -lm -ldl && \
	  $(android_cc) -shared -Wl,--no-undefined \
	    -Wl,-soname,libgnarl-$(LIB_VERSION).so -o libgnarl-$(LIB_VERSION).so \
	    -Wl,-Map,libgnarl-$(LIB_VERSION).so.map \
	    -Wl,--whole-archive libgnarl_pic.a -Wl,--no-whole-archive \
	    -L. -lgnat-$(LIB_VERSION) && \
	  ln -sfn libgnat-$(LIB_VERSION).so libgnat.so && \
	  ln -sfn libgnarl-$(LIB_VERSION).so libgnarl.so
	# They have object files of the NDK
	android/notice.sh "$(android_ndk_bin)" $(android_stash) \
	  $(android_stash)/lib*.map
	$(RM) $(android_stash)/lib*.map
	$(RMDIR) $(RTS)
	$(MAKE) quicklib LN_S="cp -p"
	$(RM) $(android_stash)/build.cgpr
	$(MV) $(android_stash)/* $(RTS)
	$(MV) $(RTS)/lib*.a $(RTS)/lib*.so $(RTSLIB)
	$(RMDIR) $(android_stash) $(RTSOBJ)
	@echo "$(android_triple): runtime in $(RTS)"

# Optionally include sub makefile

-include Makefile.target
