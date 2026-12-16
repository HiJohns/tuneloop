# Agreement PDF CJK font

`DroidSansFallback.ttf` is embedded into the Go binary (`backend/assets/assets.go`,
`go:embed`) for server-side agreement instance PDF rendering (#3427).

- Upstream: <https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/2d8961d99f3aa559dbd4b78b716ab36c456b43e1/data/fonts/DroidSansFallback.ttf>
- Upstream repo / commit: `aosp-mirror/platform_frameworks_base` @ `2d8961d99f3aa559dbd4b78b716ab36c456b43e1`
- Size: `3451900` bytes
- SHA-256: `21b96a0377f067833a93af3082eb28d4ffab7a8cd46bfd513286f1d64b7b0949`
- License: Apache License 2.0 (see `LICENSE-APACHE-2.0.txt`)

Reproducible fetch + verify:

```bash
curl -fsSL -o backend/assets/fonts/DroidSansFallback.ttf \
  https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/2d8961d99f3aa559dbd4b78b716ab36c456b43e1/data/fonts/DroidSansFallback.ttf
echo "21b96a0377f067833a93af3082eb28d4ffab7a8cd46bfd513286f1d64b7b0949  backend/assets/fonts/DroidSansFallback.ttf" | sha256sum -c -
```

The `.ttf` is a source input asset (licensed, pinned), not a build artifact;
`.gitattributes` marks `backend/assets/fonts/*.ttf binary` so EOL conversion
cannot change its bytes across platforms.
