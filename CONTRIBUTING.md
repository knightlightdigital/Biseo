# Contributing to Biseo

Thank you for your interest in contributing to **Biseo**! Bug fixes, features, themes, and documentation improvements are welcome.

## Getting Started

Biseo is a native macOS SwiftUI + AppKit app built with Swift Package Manager (Swift 6, macOS 14+).

> **Note:** Building requires Xcode's developer directory (for `SwiftUIMacros`). If `xcode-select` points to Command Line Tools, prefix Swift commands with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

```bash
# Run unit tests
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test

# Run the app
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift run Biseo

# Build a standalone local .app bundle (dist/Biseo.app)
./scripts/build-app.sh
```

## Pull Request Guidelines

1. Fork the repository and create a feature or bugfix branch from `main`.
2. Keep changes focused and include unit tests under `Tests/BiseoCoreTests/` for core logic changes.
3. Run `swift test` locally and confirm all tests pass before opening your PR.
4. Do not commit personal vaults, API keys, `.env` files, signing certificates, or build artifacts (`dist/`, `build/`, `.build/`).
5. Pull requests run automated unit tests via `.github/workflows/ci.yml` with read-only repository permissions.

## Contributing Themes & Plugins

- **Themes:** See [THEMES.md](THEMES.md) for the CSS variable specification. Built-in themes live in `Sources/BiseoCore/Resources/Themes/`.
- **Plugins:** See [PLUGINS.md](PLUGINS.md) for the `BiseoPlugin` architecture and command registries.

## Licensing

Biseo is source-available under the [PolyForm Noncommercial License 1.0.0](LICENSE). By submitting a pull request, you agree that your contribution will be licensed under the same license terms.
