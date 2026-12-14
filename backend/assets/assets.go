// Package assets embeds static source assets that must be available at runtime
// without depending on host-installed files.
//
// #3427: DroidSansFallback.ttf is embedded for server-side agreement PDF
// rendering (pure Go, no system CJK font / LibreOffice dependency).
package assets

import _ "embed"

// AgreementCJKFont is the embedded Apache-2.0 CJK TrueType font
// (DroidSansFallback.ttf, pinned commit + sha256; see fonts/README.md).
//
//go:embed fonts/DroidSansFallback.ttf
var AgreementCJKFont []byte
