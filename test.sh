#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Interpret together so tests exercise the same implementation without a package dependency.
cat History.swift QuickLookImage.swift FinderImageCopy.swift HistoryShortcut.swift WindowAction.swift KeyGuide.swift Actions.swift Shelf.swift tests/main.swift > build/history-tests.swift
/usr/bin/swift build/history-tests.swift
if [[ "${1:-}" == "--ui" ]]; then
    cat History.swift QuickLookImage.swift WindowAction.swift KeyGuide.swift Actions.swift Shelf.swift ShelfView.swift ShelfPanel.swift tests/preview.swift > build/preview-tests.swift
    /usr/bin/swiftc build/preview-tests.swift -o build/preview-tests
    build/preview-tests
fi
