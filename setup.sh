#!/usr/bin/env bash
# setup.sh - Scaffold a new IC Mobile dApp.

set -euo pipefail

echo "🚀 IC Mobile dApp scaffolder"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_status() { echo -e "${GREEN}[INFO]${NC} $1"; }
print_warn()   { echo -e "${YELLOW}[WARN]${NC} $1"; }
print_error()  { echo -e "${RED}[ERROR]${NC} $1"; }

if [[ -z "${IN_NIX_SHELL:-}" ]]; then
  print_error "Enter the Nix shell via direnv or run \`nix develop .#default\`."
  exit 1
fi

require_nix_command() {
  local cmd="$1"
  local path
  local resolved

  path=$(command -v "$cmd" 2>/dev/null) || {
    print_error "$cmd required (enter Nix shell: direnv allow or nix develop .#default)"
    exit 1
  }

  resolved="$path"
  if [[ -L "$path" ]]; then
    local link
    link=$(readlink "$path" 2>/dev/null || true)
    if [[ -n "$link" ]]; then
      if [[ "$link" = /* ]]; then
        resolved="$link"
      else
        local link_dir
        local link_base
        link_dir=$(dirname "$link")
        link_base=$(basename "$link")
        resolved="$(cd "$(dirname "$path")/$link_dir" && pwd)/$link_base"
      fi
    fi
  fi

  if [[ "$resolved" != /nix/store/* ]]; then
    print_error "$cmd must resolve to /nix/store (enter Nix shell: direnv allow or nix develop .#default)"
    exit 1
  fi
}

# Prereqs
check_prerequisites() {
  print_status "Checking prerequisites..."
  require_nix_command node
  require_nix_command pnpm
  require_nix_command rustc
  require_nix_command cargo
  require_nix_command dfx
  require_nix_command npx
  if command -v rustup >/dev/null; then
    if ! rustup target list --installed | grep -q "wasm32-unknown-unknown"; then
      print_warn "Adding Rust wasm32-unknown-unknown target"
      rustup target add wasm32-unknown-unknown || true
    fi
  else
    print_warn "rustup not found; ensure wasm32-unknown-unknown target is installed"
  fi
  print_status "Prerequisites OK"
}

# Prompt for project name
get_project_name() {
  while true; do
    read -rp "Enter project name (default: dapp): " PROJECT_NAME
    PROJECT_NAME=${PROJECT_NAME:-dapp}
    if [[ "$PROJECT_NAME" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]; then
      print_status "Project name: $PROJECT_NAME"
      break
    else
      print_error "Invalid name. Use letters, numbers, hyphens, underscores; start with a letter."
    fi
  done

  # Derived identifiers
  BACKEND_CANISTER_NAME="${PROJECT_NAME}_backend"
  BACKEND_CANISTER_NAME_UPPER=$(echo "$BACKEND_CANISTER_NAME" | tr '[:lower:]-' '[:upper:]_')
}

# Create root folder
create_root() {
  if [[ -d "$PROJECT_NAME" ]] && [[ -n "$(ls -A "$PROJECT_NAME" 2>/dev/null)" ]]; then
    print_error "Directory '$PROJECT_NAME' already exists and is not empty."
    exit 1
  fi
  print_status "Creating project folder: $PROJECT_NAME"
  mkdir -p "$PROJECT_NAME"
  cd "$PROJECT_NAME"
}

# Write dfx + Rust backend template
write_backend() {
  print_status "Writing Rust canister and dfx workspace..."

  mkdir -p "src/$BACKEND_CANISTER_NAME/src"

  # Cargo workspace
  cat > Cargo.toml <<EOF
[workspace]
members = [
    "src/$BACKEND_CANISTER_NAME"
]
resolver = "2"
EOF

  # Canister Cargo.toml
  cat > "src/$BACKEND_CANISTER_NAME/Cargo.toml" <<EOF
[package]
name = "$BACKEND_CANISTER_NAME"
version = "0.1.0"
edition = "2021"

[lib]
crate-type = ["cdylib"]

[dependencies]
candid = "0.10"
ic-cdk = "0.17"
ic-cdk-timers = "0.11"
EOF

  # Canister source
  cat > "src/$BACKEND_CANISTER_NAME/src/greeting.rs" <<'EOF'
pub fn make_greeting(name: &str) -> String {
    format!("Hello, {}!", name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_hello_name() {
        assert_eq!(make_greeting("World"), "Hello, World!");
        assert_eq!(make_greeting(""), "Hello, !");
    }
}
EOF

  cat > "src/$BACKEND_CANISTER_NAME/src/lib.rs" <<'EOF'
mod greeting;

#[ic_cdk::query]
fn greet(name: String) -> String {
    greeting::make_greeting(&name)
}
EOF

  # Candid
  cat > "src/$BACKEND_CANISTER_NAME/$BACKEND_CANISTER_NAME.did" <<'EOF'
service : {
    "greet": (text) -> (text) query;
}
EOF

  # dfx.json
  cat > dfx.json <<EOF
{
  "canisters": {
    "$BACKEND_CANISTER_NAME": {
      "candid": "src/$BACKEND_CANISTER_NAME/$BACKEND_CANISTER_NAME.did",
      "package": "$BACKEND_CANISTER_NAME",
      "type": "rust"
    }
  },
  "defaults": {
    "build": { "args": "", "packtool": "" }
  },
  "output_env_file": ".env",
  "version": 1
}
EOF
}

# Write helper scripts at root
write_root_scripts() {
  print_status "Writing helper scripts..."

  mkdir -p scripts

  # set-env.js (promote DFX vars to EXPO_PUBLIC_*)
  cat > scripts/set-env.js <<'EOF'
// scripts/set-env.js
// Reads the DFX env block from .env, maps variables to Expo-visible
// EXPO_PUBLIC_* form, and appends a generated block to mobile/.env.
const fs = require('fs');
const path = require('path');

const repoRoot = path.join(__dirname, '..');
const sourceEnvPath = path.join(repoRoot, '.env');
const mobileEnvPath = path.join(repoRoot, 'mobile', '.env');

const DFX_START = '# DFX CANISTER ENVIRONMENT VARIABLES';
const DFX_END = '# END DFX CANISTER ENVIRONMENT VARIABLES';
const GENERATED_START = '# BEGIN AUTO-GENERATED FROM DFX CANISTER ENVIRONMENT VARIABLES';
const GENERATED_END = '# END AUTO-GENERATED FROM DFX CANISTER ENVIRONMENT VARIABLES';

if (!fs.existsSync(sourceEnvPath)) {
  console.error(`Could not find source env file: ${sourceEnvPath}`);
  process.exit(1);
}

const sourceEnv = fs.readFileSync(sourceEnvPath, 'utf8');
const lines = sourceEnv.split(/\r?\n/);

let inSection = false;
const sectionLines = [];
for (const line of lines) {
  if (line.trim().startsWith(DFX_START)) { inSection = true; continue; }
  if (line.trim().startsWith(DFX_END)) { break; }
  if (inSection) sectionLines.push(line);
}

if (sectionLines.length === 0) {
  console.error('Could not find the DFX CANISTER ENVIRONMENT VARIABLES section in .env');
  process.exit(1);
}

const transformed = [];
let expoNetwork = null;
for (const rawLine of sectionLines) {
  const line = rawLine.trim();
  if (!line || line.startsWith('#')) continue;
  const match = line.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/);
  if (!match) continue;
  const [, key, value] = match;

  const canisterMatch = key.match(/^CANISTER_ID_(.+)$/);
  if (canisterMatch) {
    const name = canisterMatch[1];
    transformed.push(`EXPO_PUBLIC_${name}_CANISTER_ID=${value}`);
    continue;
  }
  if (key === 'DFX_NETWORK') {
    expoNetwork = value.replace(/^['"]|['"]$/g, '');
    transformed.push(`EXPO_PUBLIC_${key}=${value}`);
    continue;
  }
  if (key === 'DFX_VERSION') {
    transformed.push(`EXPO_PUBLIC_${key}=${value}`);
    continue;
  }
}

if (expoNetwork) {
  const host = expoNetwork === 'local' ? 'http://localhost:4943' : 'https://ic0.app';
  transformed.push(`EXPO_PUBLIC_IC_HOST=${host}`);
}

if (transformed.length === 0) {
  console.error('No assignable variables found in the DFX section to transform.');
  process.exit(1);
}

let mobileEnv = '';
if (fs.existsSync(mobileEnvPath)) {
  mobileEnv = fs.readFileSync(mobileEnvPath, 'utf8');
}

const startIdx = mobileEnv.indexOf(GENERATED_START);
const endIdx = mobileEnv.indexOf(GENERATED_END);
if (startIdx !== -1 && endIdx !== -1 && endIdx > startIdx) {
  const before = mobileEnv.slice(0, startIdx).replace(/\n+$/, '\n');
  const after = mobileEnv.slice(endIdx + GENERATED_END.length).replace(/^\n+/, '');
  mobileEnv = before + after;
}

const generatedBlock = [GENERATED_START, ...transformed, GENERATED_END, ''].join('\n');

let output = mobileEnv;
if (output && !output.endsWith('\n')) output += '\n';
output += generatedBlock;

fs.writeFileSync(mobileEnvPath, output);

console.log(`\n🎉 Updated ${path.relative(repoRoot, mobileEnvPath)} with Expo-ready DFX env vars:`);
for (const line of transformed) {
  const [k, v] = line.split('=');
  console.log(`  - ${k}=${v}`);
}
EOF

  # codex-setup helper (optional)
  cat > scripts/codex-setup.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

echo "[codex] Ensuring pnpm and Node are available..."
command -v node >/dev/null || { echo "Node.js required"; exit 1; }
command -v pnpm >/dev/null || { echo "pnpm required"; exit 1; }

echo "[codex] Installing mobile dependencies..."
pnpm -C mobile install --frozen-lockfile || pnpm -C mobile install

echo "[codex] Syncing Expo env from ./.env (if present)..."
if [ -f ./.env ]; then
  node scripts/set-env.js || true
else
  echo "[codex] ./.env not found; writing minimal local defaults to mobile/.env"
  {
    echo "EXPO_PUBLIC_DFX_NETWORK=local"
    echo "EXPO_PUBLIC_IC_HOST=http://localhost:4943"
  } >> mobile/.env
fi

echo "[codex] Type-checking mobile (no emit)..."
pnpm -C mobile exec tsc --noEmit || true

echo "[codex] Setup complete."
EOF
  chmod +x scripts/codex-setup.sh || true
}

# Write root package.json
write_root_package_json() {
  print_status "Writing root package.json..."
  cat > package.json <<'EOF'
{
  "name": "ic-mobile-dapp",
  "version": "1.0.0",
  "scripts": {
    "env:set": "node scripts/set-env.js",
    "start": "pnpm run dfx:start && pnpm run deploy:local && pnpm run mobile:start",
    "dfx:start": "dfx start --clean --background",
    "dfx:stop": "dfx stop",
    "deploy:local": "dfx deploy && dfx generate",
    "deploy:ic": "dfx build && dfx deploy --network ic && dfx generate",
    "mobile:start": "cd mobile && pnpm start",
    "mobile:install": "cd mobile && pnpm install",
    "clean": "dfx stop || true && rm -rf .dfx && cd mobile && rm -rf node_modules && pnpm install",
    "test": "pnpm -C mobile test",
    "test:watch": "pnpm -C mobile test:watch",
    "test:ci": "pnpm -C mobile test:ci",
    "e2e:detox:ios": "pnpm -C mobile e2e:detox:ios",
    "e2e:detox:android": "pnpm -C mobile e2e:detox:android",
    "e2e:maestro:ios": "maestro test mobile/maestro/basic.yaml",
    "e2e:maestro:android": "maestro test mobile/maestro/basic.android.yaml",
    "eas:build:ios:dev": "pnpm -C mobile eas:build:ios:dev",
    "eas:build:android:dev": "pnpm -C mobile eas:build:android:dev",
    "detox:pull:ios": "pnpm -C mobile detox:pull:ios",
    "detox:pull:android": "pnpm -C mobile detox:pull:android"
  },
  "devDependencies": {
    "concurrently": "^8.0.0"
  }
}
EOF
}

# Create Expo app and write mobile files
write_mobile() {
  print_status "Creating Expo app (blank TypeScript)..."
  npx --yes create-expo-app mobile --template blank-typescript >/dev/null 2>&1 || npx create-expo-app mobile --template blank-typescript

  print_status "Writing mobile package.json and configs..."
  cat > mobile/package.json <<'EOF'
{
  "name": "mobile",
  "version": "1.0.0",
  "main": "index.ts",
  "scripts": {
    "start": "expo start",
    "android": "expo start --android",
    "ios": "expo start --ios",
    "web": "expo start --web",
    "typecheck": "tsc --noEmit",
    "test": "jest",
    "test:watch": "jest --watch",
    "test:ci": "jest --ci --runInBand",
    "e2e:detox:ios": "detox test -c ios.sim.debug",
    "e2e:detox:android": "detox test -c android.emu.debug",
    "eas:build:ios:dev": "eas build -p ios --profile development",
    "eas:build:android:dev": "eas build -p android --profile development",
    "detox:pull:ios": "bash scripts/detox-fetch.sh ios",
    "detox:pull:android": "bash scripts/detox-fetch.sh android"
  },
  "dependencies": {
    "@dfinity/agent": "^3.2.2",
    "@dfinity/auth-client": "^3.2.2",
    "@dfinity/candid": "^3.2.2",
    "@dfinity/principal": "^3.2.2",
    "@expo/metro-runtime": "~5.0.4",
    "@react-native-community/netinfo": "^11.4.1",
    "@tanstack/react-query": "^5.87.1",
    "buffer": "^6.0.3",
    "expo": "~53.0.22",
    "expo-constants": "~17.1.7",
    "expo-status-bar": "~2.2.3",
    "process": "^0.11.10",
    "react": "19.0.0",
    "react-dom": "19.0.0",
    "react-native": "0.79.6",
    "react-native-get-random-values": "^1.11.0",
    "react-native-url-polyfill": "^2.0.0",
    "react-native-web": "^0.20.0",
    "text-encoding": "^0.7.0"
  },
  "devDependencies": {
    "@babel/core": "^7.25.2",
    "@babel/plugin-transform-class-static-block": "^7.28.3",
    "@babel/plugin-transform-modules-commonjs": "^7.25.9",
    "@babel/preset-flow": "^7.25.9",
    "@babel/preset-typescript": "^7.25.9",
    "@testing-library/jest-native": "^5.4.3",
    "@testing-library/react-native": "^12.5.3",
    "@types/jest": "^29.5.12",
    "@types/react": "~19.0.10",
    "@types/react-native": "^0.72.8",
    "babel-jest": "^29.7.0",
    "detox": "^20.18.3",
    "jest": "^29.7.0",
    "jest-circus": "^29.7.0",
    "jest-expo": "~53.0.0",
    "react-test-renderer": "19.0.0",
    "typescript": "~5.8.3"
  },
  "private": true
}
EOF

  # babel, tsconfig, metro
  cat > mobile/babel.config.js <<'EOF'
module.exports = function (api) {
    api.cache(true);
    return {
        presets: ['babel-preset-expo'],
        plugins: [
          '@babel/plugin-transform-class-static-block'
        ],
  };
};
EOF

  cat > mobile/tsconfig.json <<'EOF'
{
  "extends": "expo/tsconfig.base",
  "compilerOptions": {
    "strict": true,
    "baseUrl": ".",
    "paths": {
      "@/*": ["src/*"],
      "@declarations/*": ["../src/declarations/*"]
    }
  },
  "include": [
    "**/*.ts",
    "**/*.tsx",
    "../src/declarations/**/*.d.ts"
  ]
}
EOF

  cat > mobile/metro.config.js <<'EOF'
const { getDefaultConfig } = require('expo/metro-config');
const path = require('path');

const config = getDefaultConfig(__dirname);

config.resolver.sourceExts.push('cjs');
config.watchFolders = [
  path.resolve(__dirname, '../src/declarations'),
  path.resolve(__dirname, '../src'),
];
config.resolver.nodeModulesPaths = [
  path.resolve(__dirname, 'node_modules'),
  path.resolve(__dirname, '../node_modules'),
];
config.resolver.alias = {
  '@declarations': path.resolve(__dirname, '../src/declarations'),
  '@': path.resolve(__dirname, 'src'),
};
config.resolver.assetExts.push('wasm');

module.exports = config;
EOF

  # env files
  mkdir -p mobile
  if [ ! -f mobile/.env ]; then
    cat > mobile/.env <<'EOF'
# Local development defaults
EXPO_PUBLIC_DFX_NETWORK=local
EXPO_PUBLIC_IC_HOST=http://localhost:4943

# Auto-generated DFX vars (appended by scripts/set-env.js)
# BEGIN AUTO-GENERATED FROM DFX CANISTER ENVIRONMENT VARIABLES
# (run: pnpm env:set)
# END AUTO-GENERATED FROM DFX CANISTER ENVIRONMENT VARIABLES
EOF
  fi
  if [ ! -f mobile/.env.production ]; then
    cat > mobile/.env.production <<'EOF'
EXPO_PUBLIC_DFX_NETWORK=ic
EXPO_PUBLIC_IC_HOST=https://ic0.app
EOF
  fi

  # polyfills + source files
  mkdir -p mobile/src/{config,services,hooks,types,components} mobile/jest/mocks mobile/e2e mobile/maestro mobile/scripts mobile/assets

  cat > mobile/src/polyfills.ts <<'EOF'
import 'react-native-get-random-values';
import 'react-native-url-polyfill/auto';
import { Buffer } from 'buffer';

if (typeof global.Buffer === 'undefined') {
  (global as any).Buffer = Buffer as any;
}

if (typeof (global as any).TextEncoder === 'undefined') {
  const { TextEncoder, TextDecoder } = require('text-encoding');
  ;(global as any).TextEncoder = TextEncoder;
  ;(global as any).TextDecoder = TextDecoder;
}

if (typeof (global as any).process === 'undefined') {
  ;(global as any).process = require('process');
}
EOF

  cat > mobile/index.ts <<'EOF'
import { registerRootComponent } from 'expo';
import App from './App';
registerRootComponent(App);
EOF

  cat > mobile/App.tsx <<'EOF'
import { StatusBar } from 'expo-status-bar';
import { StyleSheet, View } from 'react-native';
import { QueryClientProvider } from '@tanstack/react-query';
import { Hello } from './src/components/Hello';
import { queryClient, configureReactQueryLifecycle } from './src/config/react-query';

configureReactQueryLifecycle();

export default function App() {
    return (
        <QueryClientProvider client={queryClient}>
            <View style={styles.container} testID="app-root">
                <Hello />
                <StatusBar style="auto" />
            </View>
        </QueryClientProvider>
    );
}

const styles = StyleSheet.create({
    container: {
        flex: 1,
        backgroundColor: '#fff',
        alignItems: 'center',
        justifyContent: 'center',
    },
});
EOF

  cat > mobile/src/components/Hello.tsx <<'EOF'
import React from 'react';
import { Text } from 'react-native';
import { useCanister, useCanisterQuery } from '../hooks/useCanister';

export function Hello() {
  const { isInitialized, service } = useCanister();

  const {
    data: greet,
    isFetching: isGreetingLoading,
    error,
  } = useCanisterQuery('backend', 'greet', () => service.greet(), [], {
    enabled: isInitialized,
    staleTime: 30_000,
  });

  const greetingError = error ? (error instanceof Error ? error.message : String(error)) : null;

  return (
    <>
      {isGreetingLoading && <Text testID="greet-loading">Loading...</Text>}
      {greetingError && <Text testID="greet-error">Error: {greetingError}</Text>}
      {greet && (
        <Text testID="greet-text">
          Open up App.tsx to start working on your app! {greet}
        </Text>
      )}
    </>
  );
}
EOF

  cat > mobile/src/config/react-query.ts <<'EOF'
declare var module: { hot?: { dispose(callback: () => void): void } };

import { AppState, AppStateStatus } from 'react-native';
import { focusManager, onlineManager, QueryClient } from '@tanstack/react-query';

type NetInfoModule = typeof import('@react-native-community/netinfo');

let lifecycleConfigured = false;

export const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      staleTime: 30_000,
      gcTime: 5 * 60_000,
      refetchOnWindowFocus: true,
      refetchOnReconnect: true,
      refetchOnMount: false,
      retry: 2,
    },
    mutations: {
      retry: 1,
    },
  },
});

export const configureReactQueryLifecycle = async () => {
  if (lifecycleConfigured) return;
  lifecycleConfigured = true;

  const onAppStateChange = (state: AppStateStatus) => {
    const isFocused = state === 'active';
    focusManager.setFocused(isFocused);
  };

  onAppStateChange(AppState.currentState);
  const appStateSubscription = AppState.addEventListener('change', onAppStateChange);

  try {
    const NetInfo: NetInfoModule = await import('@react-native-community/netinfo');
    const netUnsub = NetInfo.addEventListener((state) => {
      const online = Boolean(state.isConnected && (state.isInternetReachable ?? true));
      onlineManager.setOnline(online);
    });

    if ((module as any).hot) {
      (module as any).hot.dispose(() => {
        appStateSubscription.remove();
        netUnsub();
      });
    }
  } catch (_e) {
    onlineManager.setOnline(true);
    if ((module as any).hot) {
      (module as any).hot.dispose(() => {
        appStateSubscription.remove();
      });
    }
  }
};
EOF

  # canisters.ts with dynamic canister and env var names
  cat > mobile/src/config/canisters.ts <<EOF
// mobile/src/config/canisters.ts
import { HttpAgent } from '@dfinity/agent';
import { AuthClient } from '@dfinity/auth-client';
import { createActor as createBackendActor } from '@declarations/$BACKEND_CANISTER_NAME';
import { _SERVICE as BackendService } from '@declarations/$BACKEND_CANISTER_NAME/$BACKEND_CANISTER_NAME.did';

export const NETWORK = process.env.EXPO_PUBLIC_DFX_NETWORK as string | undefined;
export const HOST = NETWORK === 'local' ? 'http://localhost:4943' : 'https://ic0.app';

export const CANISTER_IDS = {
    backend: process.env.EXPO_PUBLIC_${BACKEND_CANISTER_NAME_UPPER}_CANISTER_ID,
} as const;

export interface CanisterConfig {
    canisterId: string;
    host: string;
    createActor: (canisterId: string, options?: any) => any;
}

export const CANISTERS: Record<string, CanisterConfig> = {
    backend: {
        canisterId: CANISTER_IDS.backend as unknown as string,
        host: HOST,
        createActor: createBackendActor,
    },
};

export const createAuthenticatedActor = async <T>(
    canisterName: keyof typeof CANISTERS,
    authClient: AuthClient
): Promise<T> => {
    const canisterConfig = CANISTERS[canisterName];
    const identity = await authClient.getIdentity();

    const agent = new HttpAgent({ host: canisterConfig.host, identity });
    if (NETWORK === 'local') { await agent.fetchRootKey(); }
    return canisterConfig.createActor(canisterConfig.canisterId, { agent }) as T;
};

export const createAnonymousActor = async <T>(
    canisterName: keyof typeof CANISTERS
): Promise<T> => {
    const canisterConfig = CANISTERS[canisterName];
    const agent = new HttpAgent({ host: canisterConfig.host });
    if (NETWORK === 'local') { await agent.fetchRootKey(); }
    return canisterConfig.createActor(canisterConfig.canisterId, { agent }) as T;
};

export type { BackendService };
EOF

  cat > mobile/src/hooks/useCanister.ts <<'EOF'
import { useMemo } from 'react';
import {
  useMutation,
  useQuery,
  useQueryClient,
  QueryKey,
  UseQueryOptions,
  UseMutationOptions,
} from '@tanstack/react-query';
import { icService, ICService } from '../services/ic-service';

export const canisterKey = (
  name: string,
  method: string,
  ...params: unknown[]
) => ['canister', name, method, ...params] as const;

type UseCanisterState = {
  isInitialized: boolean;
  isAuthenticated: boolean;
  isLoading: boolean;
  error: string | null;
};

type UseCanisterReturn = UseCanisterState & {
  login: () => Promise<boolean>;
  logout: () => Promise<void>;
  service: ICService;
  retry: () => Promise<void>;
};

export const useCanister = (): UseCanisterReturn => {
  const queryClient = useQueryClient();

  const initQuery = useQuery({
    queryKey: ['canister', 'auth', 'initialize'],
    queryFn: async () => {
      await icService.initialize();
      return { isAuthenticated: icService.isAuthenticated };
    },
    staleTime: Infinity,
    gcTime: Infinity,
    retry: 1,
  });

  const loginMutation = useMutation({
    mutationFn: () => icService.login(),
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ['canister'] });
    },
  });

  const logoutMutation = useMutation({
    mutationFn: () => icService.logout(),
    onSuccess: async () => {
      await queryClient.invalidateQueries({ queryKey: ['canister'] });
    },
  });

  const state: UseCanisterState = useMemo(
    () => ({
      isInitialized: initQuery.status !== 'pending',
      isAuthenticated:
        (initQuery.data?.isAuthenticated ?? false) || icService.isAuthenticated,
      isLoading:
        initQuery.status === 'pending' ||
        loginMutation.status === 'pending' ||
        logoutMutation.status === 'pending',
      error:
        (initQuery.error instanceof Error && initQuery.error.message) ||
        (loginMutation.error instanceof Error && loginMutation.error.message) ||
        (logoutMutation.error instanceof Error && logoutMutation.error.message) ||
        null,
    }),
    [initQuery, loginMutation.status, loginMutation.error, logoutMutation.status, logoutMutation.error]
  );

  return {
    ...state,
    login: async () => Boolean(await loginMutation.mutateAsync()),
    logout: async () => { await logoutMutation.mutateAsync(); },
    service: icService,
    retry: async () => { await initQuery.refetch(); },
  };
};

export function useCanisterQuery<TData, TError = unknown, TParams extends unknown[] = []>(
  name: string,
  method: string,
  fetcher: (...params: TParams) => Promise<TData>,
  params: TParams,
  options?: Omit<UseQueryOptions<TData, TError, TData, QueryKey>, 'queryKey' | 'queryFn'> & {
    refetchInterval?: number | false;
  }
) {
  return useQuery<TData, TError, TData, QueryKey>({
    queryKey: canisterKey(name, method, ...params),
    queryFn: () => fetcher(...params),
    staleTime: options?.staleTime ?? 30_000,
    refetchInterval: options?.refetchInterval,
    ...options,
  });
}

export function useCanisterMutation<TVariables, TData = unknown, TError = unknown, TContext = unknown>(
  name: string,
  method: string,
  mutator: (variables: TVariables) => Promise<TData>,
  options?: Omit<UseMutationOptions<TData, TError, TVariables, TContext>, 'mutationFn'> & {
    invalidate?: QueryKey[] | ((data: TData, variables: TVariables) => QueryKey[]);
  }
) {
  const queryClient = useQueryClient();

  return useMutation<TData, TError, TVariables, TContext>({
    mutationFn: mutator,
    onSuccess: async (data, variables, ctx) => {
      const keys = typeof options?.invalidate === 'function'
        ? options.invalidate(data, variables)
        : options?.invalidate;

      if (Array.isArray(keys) && keys.length) {
        await Promise.all(keys.map((key) => queryClient.invalidateQueries({ queryKey: key })));
      } else {
        await queryClient.invalidateQueries({ queryKey: ['canister', name] });
      }

      if (options?.onSuccess) {
        await options.onSuccess(data, variables, ctx);
      }
    },
    ...options,
  });
}
EOF

  cat > mobile/src/services/ic-service.ts <<'EOF'
import { AuthClient } from '@dfinity/auth-client';
import { Identity } from '@dfinity/agent';
import {
    createAuthenticatedActor,
    createAnonymousActor,
    BackendService,
    NETWORK
} from '../config/canisters';

export class ICService {
    private authClient: AuthClient | null = null;
    private identity: Identity | null = null;
    private backendActor: BackendService | null = null;

    async initialize(): Promise<void> {
        try {
            this.authClient = await AuthClient.create();

            if (await this.authClient.isAuthenticated()) {
                this.identity = this.authClient.getIdentity();
                await this.initializeActors();
            } else {
                await this.initializeAnonymousActors();
            }
        } catch (error) {
            console.error('Failed to initialize IC service:', error);
            throw new Error('IC service initialization failed');
        }
    }

    async login(): Promise<boolean> {
        if (!this.authClient) {
            throw new Error('AuthClient not initialized');
        }

        return new Promise((resolve) => {
            this.authClient!.login({
                identityProvider: NETWORK === 'local'
                    ? `http://localhost:4943/?canisterId=${process.env.INTERNET_IDENTITY_CANISTER_ID}`
                    : 'https://identity.ic0.app',
                onSuccess: async () => {
                    this.identity = this.authClient!.getIdentity();
                    await this.initializeActors();
                    resolve(true);
                },
                onError: (error) => {
                    console.error('Login failed:', error);
                    resolve(false);
                },
            });
        });
    }

    async logout(): Promise<void> {
        if (this.authClient) {
            await this.authClient.logout();
            this.identity = null;
            this.backendActor = null;
            await this.initializeAnonymousActors();
        }
    }

    private async initializeActors(): Promise<void> {
        if (!this.authClient) return;

        try {
            this.backendActor = await createAuthenticatedActor<BackendService>(
                'backend',
                this.authClient
            );
        } catch (error) {
            console.error('Failed to initialize authenticated actors:', error);
            throw error;
        }
    }

    private async initializeAnonymousActors(): Promise<void> {
        this.backendActor = await createAnonymousActor<BackendService>('backend');
    }

    get isAuthenticated(): boolean { return this.identity !== null; }
    get backend(): BackendService | null { return this.backendActor; }
    get currentIdentity(): Identity | null { return this.identity; }

    private ensureBackendActor(): BackendService {
        if (!this.backendActor) {
            throw new Error('Backend actor not initialized. Call initialize() first.');
        }
        return this.backendActor;
    }

    async greet(): Promise<any> {
        const backend = this.ensureBackendActor();
        try {
            return await backend.greet("World");
        } catch (error) {
            console.error('Failed to get greeting:', error);
            throw error;
        }
    }
}

export const icService = new ICService();
EOF

  # Jest config and mocks
  cat > mobile/jest.config.js <<'EOF'
// Jest configuration for Expo SDK 53 + React Native 0.79
module.exports = {
    preset: 'jest-expo',
  setupFilesAfterEnv: ['@testing-library/jest-native/extend-expect'],
    transformIgnorePatterns: [],
  moduleNameMapper: {
    '^@/(.*)$': '<rootDir>/src/$1',
      '^@react-native/js-polyfills/error-guard$': '<rootDir>/jest/mocks/error-guard.js',
      '^@declarations/(.*)$': '<rootDir>/../src/declarations/$1',
  },
};
EOF

  cat > mobile/jest/mocks/error-guard.js <<'EOF'
let _globalHandler = (e, isFatal) => {
  if (isFatal) { throw e; } else { console.error(e); }
};

global.ErrorUtils = {
  setGlobalHandler: fn => { _globalHandler = fn; },
  getGlobalHandler: () => _globalHandler,
  reportError: error => { _globalHandler && _globalHandler(error, false); },
  reportFatalError: error => { _globalHandler && _globalHandler(error, true); },
  applyWithGuard: (fn, context, args) => {
    try { return fn.apply(context, args); } catch (e) { global.ErrorUtils.reportError(e); }
    return null;
  },
  applyWithGuardIfNeeded: (fn, context, args) => global.ErrorUtils.applyWithGuard(fn, context, args),
  inGuard: () => false,
  guard: fn => (...args) => global.ErrorUtils.applyWithGuard(fn, null, args),
};

module.exports = {};
EOF

  # Detox e2e skeleton
  cat > mobile/e2e/jest.config.js <<'EOF'
module.exports = {
  testTimeout: 120000,
  testRunner: 'jest-circus/runner',
  setupFilesAfterEnv: ['./init.js'],
};
EOF

  cat > mobile/e2e/init.js <<'EOF'
const detox = require('detox');
const adapter = require('detox/runners/jest/adapter');

jest.setTimeout(120000);

beforeAll(async () => { await detox.init(); }, 120000);
beforeEach(async () => { await adapter.beforeEach(); });
afterAll(async () => { await detox.cleanup(); });
EOF

  cat > mobile/e2e/first.test.e2e.ts <<'EOF'
describe('App', () => {
  it('launches and shows greet text', async () => {
    await device.launchApp({ delete: true });
    await expect(element(by.id('app-root'))).toBeVisible();
    await waitFor(element(by.id('greet-text'))).toBeVisible().withTimeout(15000);
  });
});
EOF

  # Maestro flows
  cat > mobile/maestro/basic.yaml <<'EOF'
# Maestro basic flow for the Expo app
# Requires Maestro CLI installed: https://maestro.mobile.dev
appId: host.exp.exponent
name: Basic launch and greet (iOS)
platform: iOS
steps:
  - launchApp
  - assertVisible:
      id: app-root
  - assertVisible:
      id: greet-text
EOF

  cat > mobile/maestro/basic.android.yaml <<'EOF'
# Maestro basic flow for the Expo app (Android)
# Requires Maestro CLI installed: https://maestro.mobile.dev
appId: host.exp.exponent
name: Basic launch and greet (Android)
platform: ANDROID
steps:
  - launchApp
  - assertVisible:
      id: app-root
  - assertVisible:
      id: greet-text
EOF

  cat > mobile/maestro/README.md <<'EOF'
# Maestro E2E (Scaffold)

This repo includes a minimal Maestro flow as a starting point.

Prereqs
- Install Maestro: https://maestro.mobile.dev
- Have Expo running (`pnpm start` in `mobile`) and an iOS Simulator or Android Emulator booted.

Run (iOS example)
```
maestro test mobile/maestro/basic.yaml
```

Notes
- The sample flow targets iOS and uses the Expo Go bundle id `host.exp.exponent`.
- For Android, change `platform: ANDROID` and set `appId: host.exp.exponent`.
- For reliability, prefer selecting by `id`/`testID` rather than text; add `testID` props in your components and update the flow accordingly.
EOF

  # EAS
  cat > mobile/eas.json <<'EOF'
{
  "cli": { "version": ">= 13.0.0" },
  "build": {
    "development": { "developmentClient": true, "distribution": "internal" },
    "preview": { "distribution": "internal" },
    "production": {}
  }
}
EOF

  # App config (bundle IDs use PROJECT_NAME)
  cat > mobile/app.json <<EOF
{
  "expo": {
    "name": "mobile",
    "slug": "mobile",
    "version": "1.0.0",
    "orientation": "portrait",
    "icon": "./assets/icon.png",
    "userInterfaceStyle": "light",
    "newArchEnabled": true,
    "splash": {
      "image": "./assets/splash-icon.png",
      "resizeMode": "contain",
      "backgroundColor": "#ffffff"
    },
    "ios": {
      "supportsTablet": true,
      "bundleIdentifier": "dev.$PROJECT_NAME.mobile"
    },
    "android": {
      "adaptiveIcon": {
        "foregroundImage": "./assets/adaptive-icon.png",
        "backgroundColor": "#ffffff"
      },
      "edgeToEdgeEnabled": true,
      "package": "dev.$PROJECT_NAME.mobile"
    },
    "web": { "favicon": "./assets/favicon.png" }
  }
}
EOF

  # Detox helper
  cat > mobile/scripts/detox-fetch.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Downloads latest EAS dev client build and prepares Detox binary paths.
# Usage: bash scripts/detox-fetch.sh ios|android

PLATFORM=${1:-}
if [[ "$PLATFORM" != "ios" && "$PLATFORM" != "android" ]]; then
  echo "Usage: $0 ios|android"; exit 1;
fi

ROOT_DIR=$(cd "$(dirname "$0")/.." && pwd)
BIN_DIR="$ROOT_DIR/bin"
mkdir -p "$BIN_DIR"

echo "[detox-fetch] Using EAS to download latest $PLATFORM dev client build..."

if ! command -v npx >/dev/null; then echo "npx not found (needs Node.js)"; exit 1; fi

if [[ "$PLATFORM" == "ios" ]]; then
  TARBALL="$BIN_DIR/ios-build.tar.gz"
  rm -f "$TARBALL"
  npx --yes eas-cli build:download --platform ios --latest --path "$TARBALL"
  echo "[detox-fetch] Extracting $TARBALL ..."
  tar -xzf "$TARBALL" -C "$BIN_DIR"
  APP_PATH=$(find "$BIN_DIR" -maxdepth 2 -type d -name "*.app" | head -n1 || true)
  if [[ -z "${APP_PATH:-}" ]]; then echo "[detox-fetch] Could not locate .app"; exit 1; fi
  rm -rf "$BIN_DIR/ExpoDevClient.app"
  mv "$APP_PATH" "$BIN_DIR/ExpoDevClient.app"
  echo "[detox-fetch] Prepared iOS app at bin/ExpoDevClient.app"
else
  APK_PATH="$BIN_DIR/ExpoDevClient.apk"
  rm -f "$APK_PATH"
  npx --yes eas-cli build:download --platform android --latest --path "$APK_PATH"
  echo "[detox-fetch] Prepared Android APK at bin/ExpoDevClient.apk"
fi

echo "[detox-fetch] Done. Ensure .detoxrc.js binaryPath matches bin/ExpoDevClient.*"
EOF
  chmod +x mobile/scripts/detox-fetch.sh || true

  # Ensure splash asset filename expected by app.json exists (copy default if present)
  if [ -f mobile/assets/splash.png ] && [ ! -f mobile/assets/splash-icon.png ]; then
    cp mobile/assets/splash.png mobile/assets/splash-icon.png || true
  fi
}

# Install mobile deps
install_mobile_deps() {
  print_status "Installing mobile dependencies with pnpm..."
  pnpm -C mobile install --frozen-lockfile || pnpm -C mobile install
}

# Deploy and generate declarations
deploy_and_generate() {
  print_status "Starting local replica and deploying canisters..."
  dfx stop >/dev/null 2>&1 || true
  dfx start --clean --background
  print_status "Generating Cargo.lock for Rust dependencies..."
  cargo fetch
  dfx deploy
  dfx generate
}

# Sync env for Expo
sync_env() {
  print_status "Syncing EXPO_PUBLIC_* vars into mobile/.env..."
  node scripts/set-env.js || print_warn "env sync failed; run pnpm env:set manually"
}

main() {
  check_prerequisites
  get_project_name
  create_root
  write_backend
  write_root_scripts
  write_root_package_json
  write_mobile
  install_mobile_deps
  deploy_and_generate
  sync_env

  printf "\n🎉 Project scaffolded successfully in ./%s\n" "$PROJECT_NAME"
  echo "- Canister: src/$BACKEND_CANISTER_NAME"
  echo "- Mobile app: mobile/"
  echo "- Declarations: src/declarations/ (generated by dfx)"
  echo ""
  echo "Next steps:"
  echo "1) cd $PROJECT_NAME"
  echo "2) pnpm start"
  echo "3) (optional) pnpm test or pnpm e2e:maestro:ios"
  print_status "Happy coding! 🚀"
}

main
