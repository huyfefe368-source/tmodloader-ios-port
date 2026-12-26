#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Reuse an existing Linux test window shim + pinned FNA3D/SDL2 build.
# No iOS SDK, signing, device, game files or network is used.
set -euo pipefail
: "${MONO:?}" "${MCS_EXE:?}" "${MONO_PATH:?}" "${FNA_LIB_DIR:?}" "${FRAME_TEST_SHIM_DIR:?}" "${VK_ICD_FILENAMES:?}"
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here/FrameDriver.cs.in" "$tmp/FrameDriver.cs"
"$MONO" "$MCS_EXE" -noconfig -nostdlib -r:"$MONO_PATH/mscorlib.dll" \
  -define:TMLI_MANAGED_GPU_HOST,TMLI_LINUX_RENDER_TEST \
  -out:"$tmp/ManagedFrames.exe" "$here/../ManagedFrameClient.cs" "$tmp/FrameDriver.cs"
export LD_LIBRARY_PATH="$FRAME_TEST_SHIM_DIR:$FNA_LIB_DIR:${LD_LIBRARY_PATH:-}"
timeout 30s xvfb-run -a -s '-screen 0 640x480x24' "$MONO" "$tmp/ManagedFrames.exe"
