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
# 0.4.4: 0xe0a 'mov eax,7' (b8 07..) -> 'jmp 0xf73' (e9 64 01 00 00)
# 0.4.6: 0x1176 'mov ecx,7' (b9 07..) -> 'jmp 0x11c3' (e9 48 00 00 00), o mesmo salto para a checagem do byte final
O=; N=
for c in "0xe0a b807000000 e964010000 \351\144\001\000\000" "0x1176 b907000000 e948000000 \351\110\000\000\000"; do
    set -- $c; v=$(rd "$BIN" $(($1)) 5)
    [ "$v" = "$3" ] && { echo "CSTATE: ja aplicado ($1)"; exit 0; }
    [ "$v" = "$2" ] && { O=$1; N=$3; W=$4; break; }
done
[ -n "$O" ] || { echo "bytes inesperados em 0xe0a/0x1176: adapter diferente (nem 0.4.4 nem 0.4.6), nada feito"; exit 1; }
mkdir -p "$BK"; [ -f "$BK/adapter.dylib" ] || cp -p "$BIN" "$BK/adapter.dylib"
T=$(mktemp /tmp/adapter.XXXXXX); cp -p "$BIN" "$T"
printf "$W" | dd of="$T" bs=1 seek=$((O)) conv=notrunc 2>/dev/null
[ "$(rd "$T" $((O)) 5)" = "$N" ] || { echo "falhou a conferencia"; rm -f "$T"; exit 1; }
codesign -f -s - "$T" >/dev/null 2>&1
cp -p "$T" "$BIN" && rm -f "$T"
codesign -f -s - "$B" >/dev/null 2>&1 || true
echo "CSTATE: aplicado em $O (compute com estado nao padrao compila com os valores padrao); backup em $BK"
