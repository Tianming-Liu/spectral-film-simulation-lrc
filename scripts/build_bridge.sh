#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../SpektraLab/app/SpektraLab"
case "${1:-}" in
  "") config=Debug ;;
  --release) config=Release ;;
  *) echo "usage: $0 [--release]" >&2; exit 2 ;;
esac
if [[ ! -f build/engine-macosx/libspektralab_engine.a || ! -f build/engine-macosx/EngineResources/spektralab.metallib ]]; then
  tools/build_engine_mac.sh
fi
SPK_SOURCE_REVISION="$(git rev-parse --short HEAD)" python3 gen_project.py --lr-bridge
xcodebuild -quiet -project "SpektraLab LR Bridge.xcodeproj" -scheme "SpektraLab LR Bridge" -configuration "$config" -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' -derivedDataPath build/LRBridge ARCHS=arm64 build
