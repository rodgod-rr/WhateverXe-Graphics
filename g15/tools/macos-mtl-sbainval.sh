#!/bin/bash
# MTL driver, on top of macos-mtl-sba3d.sh: the PIPE_CONTROL that sba3d writes after the compute STATE_BASE_ADDRESS
# (0x38e36: DW0 0x7a000004, DW1 0x001010a0 = DC + RT flush, CS stall) does not invalidate the state caches. Mesa does,
# after every SBA (state, constant, texture, instruction cache). Without it the walker can keep using descriptors
# (interface descriptor, binding table, sampler) fetched through the previous base addresses, i.e. a heap of an earlier
# command buffer whose GPU address the kernel driver has already freed: CAT_ERROR in GPGPU_WALKER under heavy compute.
# Change (3 bytes): DW0 0x7a000204 (+ HDC pipeline flush), DW1 0x00101cac (+ state, constant, texture, instruction inval.).
# Needs macos-mtl-sba3d.sh applied first. The __text is identical in 0.4.4 and 0.4.6.
#   sudo bash macos-mtl-sbainval.sh           apply
#   sudo bash macos-mtl-sbainval.sh remove    original bytes back
#   bash macos-mtl-sbainval.sh estado
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
B=/Library/GPUBundles/AppleIntelTGLGraphicsMTLDriver.bundle
BIN=$B/Contents/MacOS/AppleIntelTGLGraphicsMTLDriver
O=0x38e34
rd() { od -An -tx1 -j "$2" -N"$3" "$1" | tr -d " \n"; }
st() { case "$(rd "$BIN" $((O)) 10)" in 48ba0400007aa0101000) echo original;; 48ba0402007aac1c1000) echo aplicado;;
  *) echo "desconhecido (is macos-mtl-sba3d.sh applied?)";; esac; }
put() { T="$BIN.novo"; cp -p "$BIN" "$T"; printf "$(echo "$1" | sed 's/../\\x&/g')" | dd of="$T" bs=1 seek=$((O+2)) conv=notrunc 2>/dev/null
  codesign -f -s - "$T" >/dev/null 2>&1; mv -f "$T" "$BIN"; codesign -f -s - "$B" >/dev/null 2>&1 || true; }
[ -f "$BIN" ] || { echo "nao achei $BIN"; exit 1; }
case "${1:-aplicar}" in
 estado) echo "SBAINVAL: $(st)";;
 aplicar) [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
   case "$(st)" in aplicado) echo "SBAINVAL: ja aplicado";; original) put 0402007aac1c1000; echo "SBAINVAL: $(st)";;
     *) echo "SBAINVAL: $(st), nada feito"; exit 1;; esac;;
 remove) [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
   [ "$(st)" = aplicado ] || { echo "SBAINVAL: $(st)"; exit 1; }; put 0400007aa0101000; echo "SBAINVAL: $(st)";;
 *) sed -n 2,11p "$0"; exit 1;;
esac
