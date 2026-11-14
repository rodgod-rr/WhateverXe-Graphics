#!/bin/bash
# Modos do driver de video aceitos: avcfix-vame-k7 (06/11: H.264 consertado + FairPlay com o VAME), avcfix (H.264 consertado), semavc, semhw.
# Item 10: depois de atualizar o macOS OU reinstalar/atualizar o WhateverXe, confere o que foi desfeito e reaplica o shim (stencilfix) e os patches do driver de video.
# O /Library/GPUBundles vem do PACOTE do WhateverXe (org.b00t0x.WhateverXe.Common), nao do macOS: reinstalar o pacote sobrescreve o shim e os patches; uma atualizacao do macOS
# pode quebrar a compatibilidade dos kexts ou mudar MPS/Metal/AppleGVA (aí so o macos-g15-saude.sh mostra).
#   bash tools/macos-reaplica.sh estado      (sem sudo) compara com o estado validado e diz o que falta
#   sudo bash tools/macos-reaplica.sh aplicar   reaplica o que faltar (shim e patch semhw), so se os bytes forem os esperados; nunca sobrescreve no lugar (inode novo)
#   sudo bash tools/macos-reaplica.sh validar   guarda o build e os hashes atuais como "validado" (tools/macos-validado.txt) e faz copia dos bundles em /Library/G15-uhd/backup-<build>
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
REPO=$(cd "$(dirname "$0")/.." && pwd); B=/Library/GPUBundles; MT=$B/AppleIntelTGLGraphicsMTLDriver.bundle/Contents/MacOS; VAB=$B/AppleIntelTGLGraphicsVADriver.bundle
VA=$VAB/Contents/MacOS/AppleIntelTGLGraphicsVADriver; V=$REPO/tools/macos-validado.txt
hx() { xxd -s "$2" -l "$3" -p "$1" 2>/dev/null; }
h() { shasum -a 256 "$1" 2>/dev/null | cut -c1-16; }
estado_va() { local p1 p3 p0; p1=$(hx "$VA" $((0x1336f3)) 5); p0=$(hx "$VA" $((0x135d9)) 6); p3=$(hx "$VA" $((0x15f96)) 6)
  pa=$(hx "$VA" $((0x141eb)) 10); pf=$(hx "$VA" $((0x228358)) 7); pv=$(hx "$VA" $((0x24361f)) 3); pk=$(hx "$VA" $((0x16017)) 6)
  if [ "$p0" = 554889e54157 ] && [ "$p3" = 554889e54157 ] && [ "$pf" = 0f1f8000000000 ] && [ "$pv" = 54474c ] && [ "$pk" = 0f8457010000 ]; then echo avcfix-vame-k7;
  elif [ "$p0" = 554889e54157 ] && [ "$p3" = b805000000c3 ] && [ "$pf" = 0f1f8000000000 ]; then echo avcfix;
  elif [ "$p0" = 554889e54157 ] && [ "$pa" = b805000000e96d0d0000 ]; then echo semavc; elif [ "$p0" = b807000000c3 ]; then echo semhw; elif [ "$p3" = b805000000c3 ]; then echo tres
  elif [ "$p1" = 488957088b ] && [ "$p0" = 554889e54157 ] && [ "$p3" = 554889e54157 ]; then echo original; else echo desconhecido; fi; }
estado_shim() { if [ -f "$MT/impostor-real.dylib" ] && [ "$(h "$MT/impostor.dylib")" = "$(h "$REPO/tools/macos-wex-stencilfix/impostor.dylib")" ]; then echo ok; elif [ -f "$MT/impostor-real.dylib" ]; then echo diferente; else echo ausente; fi; }
val() { grep -E "^$1=" "$V" 2>/dev/null | cut -d= -f2-; }
build=$(sw_vers -buildVersion); ver=$(sw_vers -productVersion)
case "${1:-estado}" in
 estado)
  echo "macOS $ver ($build); validado: $(val versao) ($(val build))"; [ "$build" = "$(val build)" ] || echo "ATENCAO: build diferente do validado -> rodar macos-g15-saude.sh e conferir MPS/OCR/nb3d"
  s=$(estado_shim); v=$(estado_va); echo "shim stencilfix: $s | driver de video: $v (esperado: $(val modo_va || true))"
  [ "$(h "$VA")" = "$(val va_driver)" ] && echo "driver VA = validado" || echo "ATENCAO: driver VA difere do validado ($(h "$VA") vs $(val va_driver))"
  [ "$(h "$MT/AppleIntelTGLGraphicsMTLDriver")" = "$(val mtl_driver)" ] && echo "driver MTL = validado" || echo "AVISO: driver MTL difere do validado (normal depois de novoinode/codesign; o que importa e o shim)"
  [ "$s" = ok ] && { [ "$v" = semhw ] || [ "$v" = semavc ] || [ "$v" = avcfix ] || { [ "$v" = avcfix-vame-k7 ] && [ -f "$B/AppleIntelTGLGraphicsVAME.bundle/Contents/MacOS/AppleIntelTGLGraphicsVAME" ]; }; } && echo "TUDO NO LUGAR" || echo "FALTA reaplicar: sudo bash tools/macos-reaplica.sh aplicar"
  [ "$v" = avcfix-vame-k7 ] && { [ -f "$B/AppleIntelTGLGraphicsVAME.bundle/Contents/MacOS/AppleIntelTGLGraphicsVAME" ] && echo "VAME (FairPlay): instalado" || echo "ATENCAO: modo avcfix-vame-k7 sem o VAME instalado"; }
  [ "$s" = ok ] && { [ "$v" = semhw ] || [ "$v" = semavc ] || [ "$v" = avcfix ] || [ "$v" = avcfix-vame-k7 ]; } ;;
 aplicar)
  [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
  [ -f "$VA" ] && [ -f "$MT/AppleIntelTGLGraphicsMTLDriver" ] || { echo "faltam os bundles do WhateverXe em $B: reinstale o pacote do WhateverXe primeiro"; exit 1; }
  MODO=$(val modo_va); case "$MODO" in semhw|semavc|avcfix|avcfix-vame-k7) ;; *) MODO=semhw;; esac
  s=$(estado_shim); v=$(estado_va); echo "antes: shim=$s va=$v (modo a aplicar: $MODO)"
  [ "$v" = desconhecido ] && { echo "PARE: bytes do driver VA diferentes do esperado (outra versao do WhateverXe?). Nada feito; ver docs/MUDANCAS-MACOS-20261105.md"; exit 2; }
  if [ "$s" != ok ]; then bash "$REPO/tools/macos-wex-stencilfix/instalar.sh" || exit 3; fi
  BKD=/Library/G15-uhd/wex-va-original/driver   # driver novo/reinstalado: o backup antigo ficou obsoleto e o 'semhw' partiria DELE (voltaria um driver velho); guarda de lado e refaz
  if [ "$v" = original ] && [ -f "$BKD" ] && [ "$(h "$BKD")" != "$(h "$VA")" ]; then mv "$BKD" "$BKD.obsoleto-$(date +%Y%m%d%H%M)"; echo "  backup antigo do driver VA nao bate com o atual: guardado como obsoleto"; fi
  if [ "$v" = original ]; then bash "$REPO/tools/macos-patch-wex-va.sh" || exit 3; bash "$REPO/tools/macos-patch-wex-va.sh" "$MODO" || exit 3
  elif [ "$v" = tres ] || { [ "$v" != "$MODO" ] && [ "$MODO" != semhw ]; }; then bash "$REPO/tools/macos-patch-wex-va.sh" "$MODO" || exit 3; fi
  [ "$MODO" = avcfix-vame-k7 ] && { bash "$REPO/tools/macos-vame-instalar.sh" instalar || exit 3; }
  echo "depois: shim=$(estado_shim) va=$(estado_va)"; echo "REINICIE os apps (Safari, Preview, nb3d) e rode: bash tools/macos-g15-saude.sh" ;;
 validar)
  [ "$(id -u)" = 0 ] || { echo "rode com sudo"; exit 1; }
  { echo "versao=$ver"; echo "build=$build"; echo "data=$(date +%Y-%m-%d)"; echo "va_driver=$(h "$VA")"; echo "mtl_driver=$(h "$MT/AppleIntelTGLGraphicsMTLDriver")"; echo "shim=$(h "$MT/impostor.dylib")"; echo "impostor_real=$(h "$MT/impostor-real.dylib")"; echo "auxkc=$(h /Library/KernelCollections/AuxiliaryKernelExtensions.kc)"; echo "modo_va=$(estado_va)"; } > "$V"
  D=/Library/G15-uhd/backup-$build; mkdir -p "$D"; for b in AppleIntelTGLGraphicsMTLDriver AppleIntelTGLGraphicsVADriver; do rm -rf "$D/$b.bundle"; cp -Rp "$B/$b.bundle" "$D/"; done
  chown "$(stat -f %Su "$REPO")" "$V"; cat "$V"; echo "copia dos bundles em $D (para voltar: copie com INODE NOVO, nunca por cima de arquivo em uso)" ;;
 *) echo "uso: estado | aplicar | validar"; exit 1;;
esac
