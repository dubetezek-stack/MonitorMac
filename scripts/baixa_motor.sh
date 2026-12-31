#!/bin/zsh
# Baixa o motor de IA (llama.cpp, licença MIT) para vendor/llama. Versão e conferência fixas.
set -euo pipefail
V=b13866; SHA=b6934f411c173c08ce5cb22e11a28b39244d634f21f6c655e1d47da88724575f
cd "$(dirname "$0")/.."; OUT=vendor/llama
[ -f $OUT/versao.txt ] && [ "$(cat $OUT/versao.txt)" = "$V" ] && { echo "motor $V já está aqui"; exit 0; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
curl -fsSL -o "$W/m.tgz" "https://github.com/ggml-org/llama.cpp/releases/download/$V/llama-$V-bin-macos-arm64.tar.gz"
echo "$SHA  $W/m.tgz" | shasum -a 256 -c -
mkdir "$W/x"; tar xzf "$W/m.tgz" -C "$W/x"; S="$W/x/llama-$V"; mkdir -p $OUT
for f in llama-server ggml-rpc-server libllama-server-impl.dylib libllama-common.1.dylib libmtmd.1.dylib libllama.1.dylib libggml.1.dylib libggml-base.1.dylib libggml-blas.1.dylib libggml-cpu.1.dylib libggml-metal.1.dylib libggml-rpc.1.dylib LICENSE; do cp -fL "$S/$f" "$OUT/$f"; done
echo $V > $OUT/versao.txt; echo "motor $V pronto em $OUT"
