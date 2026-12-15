#!/bin/sh
#  Driver for gnatlink, target emcc: llvm-gcc compiles the binder file, emcc
#  links.  Takes $LLVM_GCC, $EMCC_COMPILE_FLAGS, $EMCC and $EMCC_LINK_FLAGS
#  from gcc_acats.py.
for a; do
   #  gnatlink gives neither the target nor the runtime for the binder file
   # shellcheck disable=SC2086
   [ "$a" = -c ] && exec "$LLVM_GCC" $EMCC_COMPILE_FLAGS "$@"
done
#  Drop what gnatlink adds for GCC but emcc does not take
for a; do
   shift
   case $a in
      -static-libgcc|-shared-libgcc|--target=*) ;;
      *) set -- "$@" "$a" ;;
   esac
done
# shellcheck disable=SC2086
exec "$EMCC" $EMCC_LINK_FLAGS "$@"
