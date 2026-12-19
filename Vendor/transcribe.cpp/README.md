# transcribe.cpp (vendored)

Speech-to-text engine used by Touch Present to run GGUF models (Parakeet, Cohere Transcribe…).

- Project: https://github.com/handy-computer/transcribe.cpp (MIT, see `licenses/`)
- Version: 0.6.0, from the release asset `transcribe-native-0.6.0-macos-arm64-metal.tar.gz`
  (SHA-256 `fd0449374270bf29e38669dbb503d9ab646b0ee6f04a6fff208f2e76c41bde2a`)
- `include/transcribe.h` comes from the `v0.6.0` tag.

The dylibs are copied into `Touch Present.app/Contents/Frameworks` by `build.sh`.
