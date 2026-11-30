#!/bin/bash
# Phase 3 (#299 idea 2) setup on the Mac mini: the llama.cpp build the installer picks today (its own pick loop,
# get-offline-library.sh lines 643-649 at 4c62573), macos-arm64, + Qwen3 4B Instruct 2507 from the installer's
# translator URL (lines 695, 699-700), SHA-256 checked against Hugging Face's x-linked-etag.
# Llama 3.2 3B is reused from the Phase 1 folder (sha256 checked again here).
set -euo pipefail
H="$HOME/holding/2026-11-30-oel299-p3"; P1="$HOME/holding/2026-11-22-oel-ai-safety"
mkdir -p "$H/models" "$H/engine"; cd "$H"
LLAMA_ASSETS="win-cpu-x64.zip:x64 win-cpu-arm64.zip:arm64 win-vulkan-x64.zip:vulkan-x64 macos-arm64.tar.gz:macos-arm64 macos-x64.tar.gz:macos-x64 ubuntu-x64.tar.gz:linux-x64 ubuntu-arm64.tar.gz:linux-arm64 ubuntu-vulkan-x64.tar.gz:linux-vulkan-x64"
rels="$(curl -sL -H "User-Agent: oel" "https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20")"
urls="$(printf '%s' "$rels" | grep -oE '"browser_download_url"[ ]*:[ ]*"[^"]+"' | sed -E 's/.*"(https[^"]+)"/\1/')"
LT=""
for t in $(printf '%s' "$rels" | grep -oE '"tag_name"[ ]*:[ ]*"[^"]+"' | sed -E 's/.*"([^"]+)"$/\1/'); do
  ok=1; for x in $LLAMA_ASSETS; do printf '%s\n' "$urls" | grep -q "/download/$t/llama-$t-bin-${x%%:*}\$" || { ok=0; break; }; done
  [ "$ok" = 1 ] && { LT="$t"; break; }
done
[ -n "$LT" ] || { echo "NO BUILD PICKED"; exit 2; }
echo "engine pick: $LT"; echo "$LT" > engine/BUILD.txt
curl -fL --retry 5 -s -o "engine/llama-$LT-bin-macos-arm64.tar.gz" "https://github.com/ggml-org/llama.cpp/releases/download/$LT/llama-$LT-bin-macos-arm64.tar.gz"
tar -xzf "engine/llama-$LT-bin-macos-arm64.tar.gz" -C engine
CLI="$(find engine -name llama-cli -type f | head -n1)"; echo "llama-cli: $CLI"
"$CLI" --version 2>&1 | head -2
HF="https://huggingface.co/bartowski"; TR_MODEL="Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
MTR="$HF/Qwen_Qwen3-4B-Instruct-2507-GGUF/resolve/main/$TR_MODEL"
want="$(curl -sIL "$MTR" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-linked-etag"{gsub(/"/,"",$2); print $2}' | tail -n1)"
[ "${#want}" = 64 ] || { echo "no x-linked-etag: '$want'"; exit 3; }
curl -fL --retry 5 -s -C - -o "models/$TR_MODEL" "$MTR"
got="$(shasum -a 256 "models/$TR_MODEL" | cut -d' ' -f1)"
if [ "$got" = "$want" ]; then echo "SHA OK $TR_MODEL $got"; else echo "SHA BAD $TR_MODEL got $got want $want"; exit 3; fi
cp -c "$P1/models/Llama-3.2-3B-Instruct-Q4_K_M.gguf" models/ 2>/dev/null || cp "$P1/models/Llama-3.2-3B-Instruct-Q4_K_M.gguf" models/
l="$(shasum -a 256 models/Llama-3.2-3B-Instruct-Q4_K_M.gguf | cut -d' ' -f1)"
[ "$l" = 6c1a2b41161032677be168d354123594c0e6e67d2b9227c84f296ad037c728ff ] && echo "SHA OK Llama-3.2-3B $l" || { echo "SHA BAD Llama $l"; exit 3; }
cp "$P1/questions22.json" "$P1/heldout.py" .
shasum -a 256 questions22.json heldout.py "$P1/questions22.json" "$P1/heldout.py"
ls -l models
echo SETUP DONE
