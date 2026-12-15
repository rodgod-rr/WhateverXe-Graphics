#!/bin/bash
# MTL driver: MPS "out of order" dispatch. With MPSIntelOutOfOrderDispatchEnable = 1 (Info.plist, MPSIntelPluginFeatureList)
# the MPS plugin calls setConcurrentDispatch (0x2b495, encoder+0x1179) and ChalExecuteKernel (0x2c96d/0x2c97a) clears the
# barrier mode of every dispatch (ChalContext+0x7af0 = 0, packet+0xf0 = 0): no PIPE_CONTROL between the walkers of the group,
# which only waits at the encoder end (EndCmdTransport). Measured with 5 Vision: 5816 of 19047 dispatches, 1454 groups.
# The sbasempre serializes these groups with the full preamble (PIPELINE_SELECT, L3, SBA). With the key at 0 they become
# serial (mode 3: AddPipeFlushCmd after each walker = CS stall + DC flush), without the rest of the preamble.
# Info.plist only, no code bytes. The bundle seal changes: re-sign with tools/macos-amfi-assina.sh (hackintosh-g15) after.
#   sudo bash macos-mtl-ooo.sh            apply (key = 0, out-of-order dispatch off)
#   sudo bash macos-mtl-ooo.sh remove     original (key = 1)
#   bash macos-mtl-ooo.sh estado
# OOO_BUNDLE=<copy of the .bundle> runs on a copy (test), without sudo.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
B=${OOO_BUNDLE:-/Library/GPUBundles/AppleIntelTGLGraphicsMTLDriver.bundle}
P=$B/Contents/Info.plist
K=:MPSIntelPluginFeatureList:MPSIntelOutOfOrderDispatchEnable
[ -f "$P" ] || { echo "nao achei $P"; exit 1; }
st() { case "$(/usr/libexec/PlistBuddy -c "Print $K" "$P" 2>/dev/null || echo x)" in 1) echo original;; 0) echo aplicado;;
  *) echo desconhecido;; esac; }
raiz() { [ -n "${OOO_BUNDLE:-}" ] || [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }; }
put() { /usr/libexec/PlistBuddy -c "Set $K $1" "$P"; codesign -f -s - "$B" >/dev/null 2>&1 || true; }
case "${1:-aplicar}" in
 estado) echo "OOO (MPS fora de ordem desligado): $(st)";;
 aplicar) raiz; case "$(st)" in aplicado) echo "OOO: ja aplicado";; original) put 0; echo "OOO: $(st)";;
     *) echo "chave inesperada: driver diferente, nada feito"; exit 1;; esac;;
 remove) raiz; [ "$(st)" = aplicado ] || { echo "OOO: $(st)"; exit 1; }; put 1; echo "OOO: $(st)";;
 *) sed -n 2,13p "$0"; exit 1;;
esac
