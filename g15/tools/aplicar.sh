#!/bin/bash
# G15: aplica, sobre o WhateverXe Graphics instalado (0.4.4, Tahoe 26.7.2 25G332), todos os patches do G15 de uma vez:
# shim stencilfix, driver de video no modo avcfix-vame-k7 (+ VAME, se estiver em g15/downloads/vame/), contorno #81, adapter
# e, no driver Metal, o prefetch da binding table em 0 (#239) e o SBA do compute em modo 3D (Wa_1607854226).
# Confere os bytes antes de cada patch e para se algo nao bater. Exige AMFI desligado (os bundles ficam com assinatura ad hoc).
#   sudo bash g15/tools/aplicar.sh          depois: reinicie (ou reabra os apps de video/Metal)
#   bash g15/tools/aplicar.sh estado        (sem sudo) o que esta aplicado
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
D=$(cd "$(dirname "$0")" && pwd); B=/Library/GPUBundles
VA=$B/AppleIntelTGLGraphicsVADriver.bundle/Contents/MacOS/AppleIntelTGLGraphicsVADriver
AD=$B/XeCompilerAdapter.bundle/Contents/MacOS/adapter.dylib
hx() { xxd -s "$2" -l "$3" -p "$1" 2>/dev/null; }
estado() {
  bash "$D/macos-reaplica.sh" estado 2>/dev/null | grep -E 'shim stencilfix|VAME'
  bash "$D/macos-mtl-btprefetch.sh" estado; bash "$D/macos-mtl-sba3d.sh" estado
  echo "VA 0x786fc4 (#81): $([ "$(hx "$VA" $((0x786fc4)) 1)" = 00 ] && echo aplicado || echo falta) | adapter 0xe0a: $([ "$(hx "$AD" $((0xe0a)) 5)" = e964010000 ] && echo aplicado || echo falta)"; }
case "${1:-aplicar}" in
 estado) estado;;
 aplicar)
  [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
  csrutil status 2>/dev/null | head -1
  if [ -f "$D/../downloads/vame/AppleIntelTGLGraphicsVAME.bundle/Contents/MacOS/AppleIntelTGLGraphicsVAME" ] || [ -f /Library/G15-uhd/vame/AppleIntelTGLGraphicsVAME.bundle/Contents/MacOS/AppleIntelTGLGraphicsVAME ]; then
    echo "1/5 shim + video (avcfix-vame-k7) + VAME"; bash "$D/macos-reaplica.sh" aplicar || exit 1
  else
    echo "1/5 shim + video (avcfix, sem o VAME: sem FairPlay)"; sed -i '' 's/^modo_va=.*/modo_va=avcfix/' "$D/macos-validado.txt"; bash "$D/macos-reaplica.sh" aplicar || exit 1
  fi
  echo "2/5 contorno do app TV (#81)"; [ "$(hx "$VA" $((0x786fc4)) 1)" = 00 ] && echo "  ja aplicado" || bash "$D/macos-va-vp81.sh" aplicar || exit 1
  echo "3/5 adapter (compute com estado nao padrao)"; bash "$D/macos-patch-wex-cstate.sh" || exit 1
  echo "4/5 Metal: prefetch da binding table em 0 (#239)"; bash "$D/macos-mtl-btprefetch.sh" aplicar || exit 1
  echo "5/5 Metal: SBA do compute em modo 3D (Wa_1607854226)"; bash "$D/macos-mtl-sba3d.sh" aplicar || exit 1
  echo; estado; echo "Reinicie.";;
 *) echo "uso: aplicar | estado"; exit 1;;
esac
