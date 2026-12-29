#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p tmp/pdfs output/pdf
for test in Smoke WritingSmoke PaperSmoke; do
  swiftc Native/Sources/ReviewDocument.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift "Native/Tests/$test.swift" -o "tmp/$test"
  "tmp/$test" "$PWD"
done
swiftc Native/Sources/ReviewDocument.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/SelectionSmoke.swift -o tmp/SelectionSmoke
tmp/SelectionSmoke

swiftc Native/Sources/ReviewDocument.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/AreaSmoke.swift -o tmp/AreaSmoke
tmp/AreaSmoke "$PWD"

swiftc Native/Sources/ReviewDocument.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/FocusSmoke.swift -o tmp/FocusSmoke
tmp/FocusSmoke "$PWD"
