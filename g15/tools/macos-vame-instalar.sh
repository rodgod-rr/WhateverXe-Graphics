#!/bin/bash
# FairPlay (Apple Music / conteudo protegido) com o video por hardware ligado (06/11, ver roteiro: 'FAIRPLAY FUNCIONANDO').
# Instala o VAME do Tiger Lake (AppleIntelMEVA, cliente do Intel ME; original 16.0.32 em downloads/vame/, copia de seguranca em
# /Library/G15-uhd/vame/) em /Library/GPUBundles e poe o driver de video no modo 'avcfix-vame-k7' (avcfix + driver procura o VAME
# do TGL + sem o patch 3, so a chave 7 do SetDriverParameter passa). 'remover' tira o VAME e volta o driver ao 'avcfix'.
#   sudo bash tools/macos-vame-instalar.sh [instalar|remover]      depois: sudo bash tools/macos-reaplica.sh validar
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
REPO=$(cd "$(dirname "$0")/.." && pwd); VAB=/Library/GPUBundles/AppleIntelTGLGraphicsVAME.bundle; SHA=677d73e17af59813
SRC=$REPO/downloads/vame/AppleIntelTGLGraphicsVAME.bundle; KEEP=/Library/G15-uhd/vame/AppleIntelTGLGraphicsVAME.bundle
h() { shasum -a 256 "$1" 2>/dev/null | cut -c1-16; }
case "${1:-instalar}" in
 instalar)
  [ "$(h "$SRC/Contents/MacOS/AppleIntelTGLGraphicsVAME")" = $SHA ] || SRC=$KEEP
  [ "$(h "$SRC/Contents/MacOS/AppleIntelTGLGraphicsVAME")" = $SHA ] || { echo "VAME original nao encontrado (nem em downloads/vame nem em $KEEP): parei"; exit 1; }
  if [ "$SRC" != "$KEEP" ]; then mkdir -p "$(dirname "$KEEP")"; rm -rf "$KEEP"; ditto "$SRC" "$KEEP"; fi
  if [ "$(h "$VAB/Contents/MacOS/AppleIntelTGLGraphicsVAME")" != $SHA ]; then
    rm -rf "$VAB"; ditto "$SRC" "$VAB" && codesign -f -s - "$VAB" >/dev/null 2>&1; chown -R root:wheel "$VAB"; echo "VAME instalado em $VAB"
  else echo "VAME ja instalado"; fi
  bash "$REPO/tools/macos-patch-wex-va.sh" avcfix-vame-k7 || exit 1
  pkill -x VTDecoderXPCService 2>/dev/null
  echo "PRONTO: feche e reabra Music, Safari e apps de video. Grave como validado: sudo bash tools/macos-reaplica.sh validar" ;;
 remover)
  rm -rf "$VAB"; bash "$REPO/tools/macos-patch-wex-va.sh" avcfix || exit 1; pkill -x VTDecoderXPCService 2>/dev/null
  echo "VAME removido e driver em avcfix. Grave como validado: sudo bash tools/macos-reaplica.sh validar" ;;
 *) echo "uso: instalar | remover"; exit 1;;
esac
