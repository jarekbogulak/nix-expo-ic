# nix-expo-ic

Development environment and scaffolding for building Expo (React Native) apps with an Internet Computer (IC) Rust canister backend — powered by Nix on macOS.

This repo provides:

- A Nix flake dev shell with Android SDK, JDK, CocoaPods, Rust (wasm), Node, pnpm, Watchman.
- A simple scaffolder (`setup.sh`) to generate a new IC mobile dApp.


## Contents

- `flake.nix`: Nix dev shell for React Native + Expo on macOS (Android + iOS tooling).
- `.envrc`: direnv settings to auto‑enter the flake shell and provide a dfx environment.
- `setup.sh`: Script to scaffold a fresh IC mobile dApp (Rust canister + Expo app).
- `<your-app>/`: A dApp you scaffold with `./setup.sh` (see below).


## Prerequisites

Choose one of the following setups:

- With Nix (recommended):
  - Nix installed
  - direnv + nix‑direnv enabled for your shell

- Without Nix:
  - Node.js 18+
  - pnpm
  - DFINITY dfx
  - Rust toolchain with `wasm32-unknown-unknown`
  - Platform SDKs as needed (Xcode for iOS, Android SDK/Emulator for Android)


## Quick Start (Nix + direnv)

From the repository root:

1) Allow direnv to manage the environment

```
direnv allow
```

This loads `.envrc`, which:
- Enters the flake dev shell from `flake.nix` (`use flake .`).
- Provides a dfx toolchain via the referenced nix environment.

2) Open a development shell manually (optional; direnv usually does this automatically):

```
nix develop
```

3) Scaffold a new dApp (see next section) and run it.

## Scaffold And Run A New dApp

Use the included scaffolder to create a fresh IC + Expo mobile dApp:

```
./setup.sh
```

When prompted, enter a project name (e.g., `my-dapp`). Then:

```
cd my-dapp
pnpm start
```

What `pnpm start` does:
- Starts a local replica (`dfx start`).
- Builds and deploys the Rust canister, generates TypeScript declarations.
- Syncs environment variables to `mobile/.env` with `EXPO_PUBLIC_*` keys.
- Launches the Expo dev server.


The script sets up:
- A Rust canister (`<name>_backend`), `dfx.json`, and workspace layout.
- An Expo TypeScript app with sensible defaults and IC wiring.
- Helper scripts (e.g., to propagate `dfx` env → `EXPO_PUBLIC_*`).


## Nix Dev Shell Notes

The dev shell defined in `flake.nix` includes:
- Android SDK components (cmdline‑tools, platforms 33/34, build‑tools 34, emulator images)
- JDK 17, CocoaPods + ios‑deploy (for iOS), Rust (stable + wasm32), Node, pnpm, Watchman

When the shell loads, it prints useful commands and sets `ANDROID_SDK_ROOT`, `JAVA_HOME`, etc. If Xcode is installed, it exposes iOS simulator commands.

You can disable Android or iOS support by editing the `allPackages` list in `flake.nix` and the corresponding shellHook hints.


## Repository Layout

```
.
├─ flake.nix            # Nix dev shell for macOS (Android + iOS)
├─ .envrc               # direnv: enter flake shell and dfx env
├─ setup.sh             # Scaffold a new IC + Expo mobile dApp
└─ <your-app>/          # Example output of the scaffolder
```


## Troubleshooting

- iOS tools not detected: Install Xcode, accept the license (`sudo xcodebuild -license accept`), and install Command Line Tools (`xcode-select --install`). Re‑enter the shell.
- Android emulator issues: Create an AVD with the images listed in `flake.nix`, then run `emulator -avd <name>`.
- Expo cannot reach canister locally: Ensure `dfx start` is running and `EXPO_PUBLIC_IC_HOST` is `http://localhost:4943` in `<your-app>/mobile/.env`.
- Missing types/actors: From your app directory, re‑deploy locally to regenerate declarations: `pnpm deploy:local`.


## See Also

- Expo docs: https://docs.expo.dev/
- Internet Computer docs (Rust): https://internetcomputer.org/docs/current/developer-docs/backend/rust/
