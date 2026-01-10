# nix-expo-ic

Development environment and scaffolding for building Expo (React Native) apps with an Internet Computer (IC) Rust canister backend — powered by Nix on macOS.

This repo provides:

- Two Nix flake dev shells: a lightweight default (Node, pnpm, Rust + wasm, dfx, Watchman) and a mobile shell with Android SDK, CocoaPods, and JDK 17.
- A simple scaffolder (`setup.sh`) to generate a new IC mobile dApp.


## Contents

- `flake.nix`: Nix dev shells for React Native + Expo on macOS (default + mobile tooling).
- `.envrc`: direnv settings to auto‑enter the default flake shell (`use flake .#default`) and provide a dfx environment.
- `setup.sh`: Script to scaffold a fresh IC mobile dApp (Rust canister + Expo app).
- `<your-app>/`: A dApp you scaffold with `./setup.sh` (see below).


## Prerequisites

Choose one of the following setups:

- With Nix (recommended):
  - Nix installed
  - direnv + nix‑direnv enabled for your shell

- Without Nix (manual setup only; `setup.sh` requires a Nix shell):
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
- Enters the default flake dev shell (`use flake .#default`).
- Provides a dfx toolchain via the flake-provided toolchain.

2) Open a development shell manually (optional; direnv usually does this automatically):

```
nix develop .#default
```

Use the full mobile tooling shell when you need Android/iOS tooling:

```
nix develop .#mobile
```

3) Scaffold a new dApp (see next section) and run it.

## Scaffold And Run A New dApp

Use the included scaffolder to create a fresh IC + Expo mobile dApp:

Ensure you're in the default Nix shell (`direnv allow` or `nix develop .#default`) before running it:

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
- Launches the Expo dev server.

To refresh Expo environment variables after deploying, run `pnpm env:set`.
To stop the local replica, run `pnpm dfx:stop`.

The script sets up:
- A Rust canister (`<name>_backend`), `dfx.json`, and workspace layout.
- An Expo TypeScript app with sensible defaults and IC wiring.
- Helper scripts (e.g., to propagate `dfx` env → `EXPO_PUBLIC_*`).


## Nix Dev Shell Notes

The flake provides two shells:
- Default shell: Node, pnpm, Rust (stable + wasm32), dfx, Watchman
- Mobile shell: adds Android SDK components (cmdline‑tools, platforms 33/34, build‑tools 34, emulator images), CocoaPods, and JDK 17

When the mobile shell loads, it prints useful commands and sets `ANDROID_SDK_ROOT`, `JAVA_HOME`, etc. If Xcode is installed, it exposes iOS simulator commands.

You can disable Android or iOS support by editing the `androidPackages`/`iosPackages` lists (or the combined `mobilePackages` list) in `flake.nix` and the corresponding shellHook hints.


## Repository Layout

```
.
├─ flake.nix            # Nix dev shells for macOS (default + mobile)
├─ .envrc               # direnv: enter default shell and dfx env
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
