#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

clang -fobjc-arc -O -c CADisplayBridge.m -o CADisplayBridge.o

swiftc -swift-version 5 -O -import-objc-header CADisplayBridge.h \
  main.swift ColorMode.swift CADisplay.swift TUI.swift GUI.swift CADisplayBridge.o -o displayctl \
  -framework AppKit -framework CoreGraphics -framework ColorSync -framework IOKit -framework QuartzCore

echo "built: $(pwd)/displayctl"
