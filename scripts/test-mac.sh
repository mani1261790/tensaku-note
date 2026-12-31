#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p tmp/pdfs output/pdf
for test in Smoke WritingSmoke PaperSmoke; do
  swiftc Native/Sources/{ReviewDocument,ReviewStore,ReviewData}.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift "Native/Tests/$test.swift" -o "tmp/$test"
  "tmp/$test" "$PWD"
done
swiftc Native/Sources/{ReviewDocument,ReviewStore,ReviewData}.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/SelectionSmoke.swift -o tmp/SelectionSmoke
tmp/SelectionSmoke

swiftc Native/Sources/{ReviewDocument,ReviewStore,ReviewData}.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/AreaSmoke.swift -o tmp/AreaSmoke
tmp/AreaSmoke "$PWD"

swiftc Native/Sources/{ReviewDocument,ReviewStore,ReviewData}.swift Native/Sources/Writing.swift Native/Sources/A3Exporter.swift Native/Sources/PDFCanvas.swift Native/Tests/FocusSmoke.swift -o tmp/FocusSmoke
tmp/FocusSmoke "$PWD"

swiftc Native/Sources/{ReviewDocument,ReviewStore,ReviewData,Writing,A3Exporter}.swift Native/Tests/ContinuitySmoke.swift -o tmp/ContinuitySmoke
folder=$(mktemp -d "$PWD/tmp/continuity.XXXXXX")
trap 'python3 -c "import shutil,sys;shutil.rmtree(sys.argv[1])" "$folder"' EXIT
for phase in edit export arranged json verify; do
  tmp/ContinuitySmoke "$folder" "$phase"
done
