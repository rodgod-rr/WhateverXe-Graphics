#!/bin/bash
# MTL driver: the compute preamble (BuildPreambleCmds 0x38c48: L3, PIPELINE_SELECT, STATE_BASE_ADDRESS with the token the
# kernel driver patches at submission) is only emitted for a new transport (+0xac) or when the packet marks a heap change.
# Other dispatches carry no SBA and the engine keeps the base addresses saved in the context, those of an earlier command
# buffer. The kernel driver gives these heaps a new GPU address per submission and frees the old one, so a batch without
# SBA can fetch state from a freed address: CAT_ERROR in GPGPU_WALKER under heavy compute. Mesa emits SBA in every batch.
# Change: 0x38c8c 'je 0x38ea7' (6 bytes) -> 6-byte nop = preamble (with the sba3d/sbainval flushes) on every dispatch.
# More commands and a CS stall per dispatch. The __text is identical in 0.4.4 and 0.4.6.
#   sudo bash macos-mtl-sbasempre.sh           apply
#   sudo bash macos-mtl-sbasempre.sh remove    original bytes back
#   bash macos-mtl-sbasempre.sh estado
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
B=/Library/GPUBundles/AppleIntelTGLGraphicsMTLDriver.bundle
BIN=$B/Contents/MacOS/AppleIntelTGLGraphicsMTLDriver
O=0x38c83
rd() { od -An -tx1 -j "$2" -N"$3" "$1" | tr -d " \n"; }
st() { case "$(rd "$BIN" $((O)) 15)" in 4180bc24ac000000000f8415020000) echo original;; 4180bc24ac00000000660f1f440000) echo aplicado;;
  *) echo desconhecido;; esac; }
put() { T="$BIN.novo"; cp -p "$BIN" "$T"; printf "$(echo "$1" | sed 's/../\\x&/g')" | dd of="$T" bs=1 seek=$((O+9)) conv=notrunc 2>/dev/null
  codesign -f -s - "$T" >/dev/null 2>&1; mv -f "$T" "$BIN"; codesign -f -s - "$B" >/dev/null 2>&1 || true; }
[ -f "$BIN" ] || { echo "nao achei $BIN"; exit 1; }
case "${1:-aplicar}" in
 estado) echo "SBASEMPRE: $(st)";;
 aplicar) [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
   case "$(st)" in aplicado) echo "SBASEMPRE: ja aplicado";; original) put 660f1f440000; echo "SBASEMPRE: $(st)";;
     *) echo "bytes inesperados: driver diferente, nada feito"; exit 1;; esac;;
 remove) [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
   [ "$(st)" = aplicado ] || { echo "SBASEMPRE: $(st)"; exit 1; }; put 0f8415020000; echo "SBASEMPRE: $(st)";;
 *) sed -n 2,11p "$0"; exit 1;;
esac
