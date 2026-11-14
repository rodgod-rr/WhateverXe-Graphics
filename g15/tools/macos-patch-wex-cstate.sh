#!/bin/bash
# nb3d (Novabench) no WhateverXe: "Metal: Error creating compute pipeline state: Xe compiler unsupported compute state".
# O XeCompilerAdapter (adapter.dylib do WhateverXe-Graphics 0.4.0, XeBuildUntranslated 0xd10) so aceita pipeline de
# compute com o estado padrao: os bytes 4..0xd6 do bloco de estado (0xd8 bytes) tem de ser zero; o Unity preenche campos
# opcionais do descritor (dicas como maximo de threads por grupo) e tudo e recusado. Este patch pula essa checagem
# (0xe0a: "mov eax,7" -> "jmp 0xf73", o caminho que so confere o byte final) e o IGC compila com os valores padrao.
# Experimental: se algum app passar a dar resultado errado ou travar, remover.
#   sudo bash macos-patch-wex-cstate.sh            aplica
#   sudo bash macos-patch-wex-cstate.sh remove     volta o adapter original
set -euo pipefail
B=/Library/GPUBundles/XeCompilerAdapter.bundle
BIN=$B/Contents/MacOS/adapter.dylib
BK=/Library/G15-uhd/wex-cstate-original
rd() { od -An -tx1 -j "$2" -N"$3" "$1" | tr -d " \n"; }
if [ "${1:-}" = remove ]; then
    [ -f "$BK/adapter.dylib" ] || { echo "sem backup em $BK"; exit 1; }
    cp -p "$BK/adapter.dylib" "$BIN" && rm -rf "$BK" && echo "CSTATE: adapter original de volta (vale para os proximos apps)"; exit 0
fi
[ -f "$BIN" ] || { echo "nao achei $BIN (o WhateverXe-Graphics esta instalado?)"; exit 1; }
v=$(rd "$BIN" $((0xe0a)) 5)
[ "$v" = e964010000 ] && { echo "CSTATE: ja aplicado"; exit 0; }
[ "$v" = b807000000 ] || { echo "bytes inesperados em 0xe0a ($v): adapter diferente, nada feito"; exit 1; }
mkdir -p "$BK"; [ -f "$BK/adapter.dylib" ] || cp -p "$BIN" "$BK/adapter.dylib"
T=$(mktemp /tmp/adapter.XXXXXX); cp -p "$BIN" "$T"
printf '\351\144\001\000\000' | dd of="$T" bs=1 seek=$((0xe0a)) conv=notrunc 2>/dev/null
[ "$(rd "$T" $((0xe0a)) 5)" = e964010000 ] || { echo "falhou a conferencia"; rm -f "$T"; exit 1; }
codesign -f -s - "$T" >/dev/null 2>&1
cp -p "$T" "$BIN" && rm -f "$T"
codesign -f -s - "$B" >/dev/null 2>&1 || true
echo "CSTATE: aplicado (compute com estado nao padrao compila com os valores padrao); backup em $BK"
