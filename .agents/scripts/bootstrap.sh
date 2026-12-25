#!/usr/bin/env bash
# Idempotent Zero-to-Hero macOS/Linux bootstrap script for YQ Web Studio.
# Covers: Core CLIs + Git identity, Playwright Chromium, Mobile stack (JDK 17,
# Android Studio/SDK/AVD, eas-cli + auth), Cloud CLIs (wrangler + auth, optional
# vercel & @github/copilot), MCP/plugin checks, repo setup, .env.local templates,
# AI skills sync, and Doctor Readiness Table.

set -euo pipefail

WORKSPACE_ROOT="${HOME}/Development/yq-web-studio"
DRY_RUN=false
SKIP_INSTALL=false
INCLUDE_COPILOT=false
INCLUDE_VERCEL=false

CONFLUENCE_URL="https://yqwebstudio.atlassian.net/wiki/spaces/ENG/pages/1507438"
ATLASSIAN_SITE="https://yqwebstudio.atlassian.net"
ATLASSIAN_CLOUD_ID="28d4c972-e577-4ff2-b3b0-4590408ed2a5"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --workspace-root <dir>  Workspace root (default: ~/Development/yq-web-studio)
  --dry-run               Preview checks and planned actions without making changes
  --skip-install          Skip brew/npm/playwright installations and npm install
  --include-copilot       Also check/install optional @github/copilot CLI
  --include-vercel        Also check/install optional vercel CLI
  -h, --help              Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workspace-root)
      WORKSPACE_ROOT="${2:?Missing value for --workspace-root}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --skip-install)
      SKIP_INSTALL=true
      shift
      ;;
    --include-copilot)
      INCLUDE_COPILOT=true
      shift
      ;;
    --include-vercel)
      INCLUDE_VERCEL=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

OS_NAME="$(uname -s)"
DOCTOR_LINES=()

add_doctor() {
  local check="$1"
  local status="$2"
  local detail="$3"
  DOCTOR_LINES+=("$(printf '%-21s | %-4s | %s' "$check" "$status" "$detail")")
}

log_step() {
  local tag="$1"
  local msg="$2"
  printf '  [%-7s] %s\n' "$tag" "$msg"
}

section() {
  printf '\n=== %s ===\n' "$1"
}

install_pkg() {
  local brew_pkg="$1"
  local apt_hint="$2"
  local label="$3"
  local is_cask="${4:-false}"

  if [[ "$DRY_RUN" == true ]]; then
    if [[ "$OS_NAME" == "Darwin" ]]; then
      if [[ "$is_cask" == true ]]; then
        log_step "DRY-RUN" "Would install $label via: brew install --cask $brew_pkg"
      else
        log_step "DRY-RUN" "Would install $label via: brew install $brew_pkg"
      fi
    else
      log_step "DRY-RUN" "Would guide apt install for $label: $apt_hint"
    fi
    return 1
  fi

  if [[ "$SKIP_INSTALL" == true ]]; then
    log_step "SKIP" "$label missing (--skip-install set)."
    return 1
  fi

  if [[ "$OS_NAME" == "Darwin" ]]; then
    if command -v brew >/dev/null 2>&1; then
      log_step "INSTALL" "Installing $label via Homebrew..."
      if [[ "$is_cask" == true ]]; then
        if brew install --cask "$brew_pkg"; then
          log_step "OK" "Installed $label."
          return 0
        fi
        log_step "WARN" "brew install --cask $brew_pkg failed. Run manually: brew install --cask $brew_pkg"
      else
        if brew install "$brew_pkg"; then
          log_step "OK" "Installed $label."
          return 0
        fi
        log_step "WARN" "brew install $brew_pkg failed. Run manually: brew install $brew_pkg"
      fi
    else
      log_step "WARN" "Homebrew not found. Install Homebrew (https://brew.sh), then run: brew install $brew_pkg"
    fi
  else
    log_step "MANUAL" "Linux detected — install $label using: $apt_hint"
  fi
  return 1
}

install_npm_global() {
  local pkg="$1"
  local cmd="$2"

  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would install $pkg via: npm install -g $pkg"
    return 1
  fi

  if [[ "$SKIP_INSTALL" == true ]]; then
    log_step "SKIP" "$pkg missing (--skip-install set). Manual: npm install -g $pkg"
    return 1
  fi

  if ! command -v npm >/dev/null 2>&1; then
    log_step "WARN" "npm not found yet; install Node.js v22+ first, then run: npm install -g $pkg"
    return 1
  fi

  log_step "INSTALL" "Installing $pkg globally via npm..."
  if npm install -g "$pkg" && command -v "$cmd" >/dev/null 2>&1; then
    log_step "OK" "Installed $pkg."
    return 0
  fi
  log_step "WARN" "Could not install $pkg globally. Fallback: npm install -g $pkg"
  return 1
}

printf '\n============================================================\n'
printf '  YQ Web Studio — Zero-to-Hero macOS/Linux Bootstrap\n'
printf '============================================================\n'
printf '  WorkspaceRoot : %s\n' "$WORKSPACE_ROOT"
printf '  OS            : %s\n' "$OS_NAME"
if [[ "$DRY_RUN" == true ]]; then
  printf '  Mode          : DRY-RUN (no changes will be made)\n'
else
  printf '  Mode          : APPLY\n'
fi

# ---------------------------------------------------------------------------
# 1. Core Developer CLIs & Git Identity
# ---------------------------------------------------------------------------
section "1. Core Developer CLIs & Git Identity"

if ! command -v git >/dev/null 2>&1; then
  install_pkg "git" "sudo apt-get update && sudo apt-get install -y git" "Git" || true
fi
if command -v git >/dev/null 2>&1; then
  GIT_VER="$(git --version)"
  log_step "PASS" "$GIT_VER"
  add_doctor "Git" "PASS" "$GIT_VER"

  GIT_NAME="$(git config --global user.name || true)"
  GIT_EMAIL="$(git config --global user.email || true)"
  if [[ -z "$GIT_NAME" || -z "$GIT_EMAIL" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "Would prompt/set git config --global user.name and user.email"
      add_doctor "Git Identity" "FAIL" "Missing user.name or user.email"
    elif [[ -t 0 ]]; then
      if [[ -z "$GIT_NAME" ]]; then
        read -r -p "  Enter your full name for Git commits: " GIT_NAME
        [[ -n "$GIT_NAME" ]] && git config --global user.name "$GIT_NAME"
      fi
      if [[ -z "$GIT_EMAIL" ]]; then
        read -r -p "  Enter your email for Git commits: " GIT_EMAIL
        [[ -n "$GIT_EMAIL" ]] && git config --global user.email "$GIT_EMAIL"
      fi
      if [[ -n "$GIT_NAME" && -n "$GIT_EMAIL" ]]; then
        log_step "PASS" "Git identity: $GIT_NAME <$GIT_EMAIL>"
        add_doctor "Git Identity" "PASS" "$GIT_NAME <$GIT_EMAIL>"
      else
        add_doctor "Git Identity" "FAIL" "Set git config --global user.name & user.email"
      fi
    else
      log_step "WARN" "Git identity missing. Run: git config --global user.name 'Your Name' && git config --global user.email 'you@example.com'"
      add_doctor "Git Identity" "FAIL" "Missing user.name / user.email"
    fi
  else
    log_step "PASS" "Git identity: $GIT_NAME <$GIT_EMAIL>"
    add_doctor "Git Identity" "PASS" "$GIT_NAME <$GIT_EMAIL>"
  fi
else
  log_step "FAIL" "git missing."
  add_doctor "Git" "FAIL" "Missing (brew install git / sudo apt install git)"
  add_doctor "Git Identity" "FAIL" "git missing"
fi

# Node.js (v22+)
NODE_MAJOR=0
NODE_VER=""
if command -v node >/dev/null 2>&1; then
  NODE_VER="$(node -v)"
  NODE_MAJOR="${NODE_VER#v}"
  NODE_MAJOR="${NODE_MAJOR%%.*}"
fi
if ! command -v node >/dev/null 2>&1 || [[ "${NODE_MAJOR:-0}" -lt 22 ]]; then
  install_pkg "node@22" "curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash - && sudo apt-get install -y nodejs" "Node.js (v22)" || true
  if command -v node >/dev/null 2>&1; then
    NODE_VER="$(node -v)"
    NODE_MAJOR="${NODE_VER#v}"
    NODE_MAJOR="${NODE_MAJOR%%.*}"
  fi
fi
if command -v node >/dev/null 2>&1 && [[ "${NODE_MAJOR:-0}" -ge 22 ]]; then
  log_step "PASS" "Node.js $NODE_VER"
  add_doctor "Node.js (v22+)" "PASS" "$NODE_VER"
elif command -v node >/dev/null 2>&1; then
  log_step "WARN" "Node.js $NODE_VER (v22+ recommended)"
  add_doctor "Node.js (v22+)" "WARN" "$NODE_VER (< v22)"
else
  log_step "FAIL" "node missing."
  add_doctor "Node.js (v22+)" "FAIL" "Missing (Node 22 LTS required)"
fi

# GitHub CLI + Auth
if ! command -v gh >/dev/null 2>&1; then
  install_pkg "gh" "sudo apt-get update && sudo apt-get install -y gh" "GitHub CLI" || true
fi
if command -v gh >/dev/null 2>&1; then
  GH_VER="$(gh --version | head -n 1)"
  log_step "PASS" "$GH_VER"
  add_doctor "GitHub CLI (gh)" "PASS" "$GH_VER"
else
  log_step "FAIL" "gh missing."
  add_doctor "GitHub CLI (gh)" "FAIL" "Missing (brew install gh / sudo apt install gh)"
fi

GH_AUTHED=false
if command -v gh >/dev/null 2>&1; then
  if gh auth status >/dev/null 2>&1; then
    GH_AUTHED=true
    log_step "PASS" "Authenticated with github.com"
    add_doctor "GitHub Auth" "PASS" "Authenticated with github.com"
  else
    log_step "WARN" "Not logged in to GitHub CLI."
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "Would run: gh auth login --web"
      add_doctor "GitHub Auth" "FAIL" "Logged out (run: gh auth login --web)"
    else
      log_step "ACTION" "Launching browser login: gh auth login --web"
      if gh auth login --web; then
        GH_AUTHED=true
        log_step "PASS" "GitHub CLI authentication complete."
        add_doctor "GitHub Auth" "PASS" "Authenticated via web login"
      else
        log_step "FAIL" "gh auth login failed. Run manually: gh auth login --web"
        add_doctor "GitHub Auth" "FAIL" "Login failed (run: gh auth login --web)"
      fi
    fi
  fi
else
  add_doctor "GitHub Auth" "FAIL" "gh CLI missing"
fi

# ---------------------------------------------------------------------------
# 2. Web PR Screenshots (Playwright + Chromium)
# ---------------------------------------------------------------------------
section "2. Web PR Screenshots (Playwright + Chromium)"

if [[ "$OS_NAME" == "Darwin" ]]; then
  PW_CACHE="${HOME}/Library/Caches/ms-playwright"
else
  PW_CACHE="${XDG_CACHE_HOME:-${HOME}/.cache}/ms-playwright"
fi

CHROMIUM_DIR=""
if [[ -d "$PW_CACHE" ]]; then
  CHROMIUM_DIR="$(find "$PW_CACHE" -maxdepth 1 -type d -name 'chromium-*' 2>/dev/null | sort -r | head -n 1 || true)"
fi

if [[ -z "$CHROMIUM_DIR" ]]; then
  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would install Playwright Chromium via: npx --yes playwright install chromium"
  elif [[ "$SKIP_INSTALL" == true ]]; then
    log_step "SKIP" "Playwright Chromium missing (--skip-install set). Manual: npx playwright install chromium"
  elif command -v npx >/dev/null 2>&1; then
    log_step "INSTALL" "Installing Playwright Chromium..."
    npx --yes playwright install chromium || log_step "WARN" "Playwright Chromium install failed"
    [[ -d "$PW_CACHE" ]] && CHROMIUM_DIR="$(find "$PW_CACHE" -maxdepth 1 -type d -name 'chromium-*' 2>/dev/null | sort -r | head -n 1 || true)"
  else
    log_step "WARN" "npx not found; install Node.js first, then run: npx playwright install chromium"
  fi
fi

if [[ -n "$CHROMIUM_DIR" ]]; then
  log_step "PASS" "Playwright Chromium ready ($(basename "$CHROMIUM_DIR"))"
  add_doctor "Playwright Chromium" "PASS" "$(basename "$CHROMIUM_DIR")"
else
  log_step "WARN" "Playwright Chromium missing. Fallback: npx playwright install chromium"
  add_doctor "Playwright Chromium" "FAIL" "Missing (npx playwright install chromium)"
fi

# ---------------------------------------------------------------------------
# 3. Mobile / Muslim Atlas Stack (JDK 17, Android Studio, SDK, AVD, EAS)
# ---------------------------------------------------------------------------
section "3. Mobile / Muslim Atlas Stack (Android + Expo/EAS)"

# JDK 17+
JAVA_MAJOR=0
JAVA_VER_LINE=""
if command -v java >/dev/null 2>&1; then
  JAVA_VER_LINE="$(java -version 2>&1 | head -n 1 || true)"
  if [[ "$JAVA_VER_LINE" =~ \"([0-9]+) ]]; then
    JAVA_MAJOR="${BASH_REMATCH[1]}"
  fi
fi
if ! command -v java >/dev/null 2>&1 || [[ "${JAVA_MAJOR:-0}" -lt 17 ]]; then
  install_pkg "temurin@17" "sudo apt-get update && sudo apt-get install -y openjdk-17-jdk" "Temurin JDK 17" "true" || true
  if command -v java >/dev/null 2>&1; then
    JAVA_VER_LINE="$(java -version 2>&1 | head -n 1 || true)"
    if [[ "$JAVA_VER_LINE" =~ \"([0-9]+) ]]; then
      JAVA_MAJOR="${BASH_REMATCH[1]}"
    fi
  fi
fi
if command -v java >/dev/null 2>&1 && [[ "${JAVA_MAJOR:-0}" -ge 17 ]]; then
  log_step "PASS" "Java ready ($JAVA_VER_LINE)"
  add_doctor "JDK 17+" "PASS" "$JAVA_VER_LINE"
else
  log_step "WARN" "JDK 17+ missing."
  add_doctor "JDK 17+" "FAIL" "Missing (brew install --cask temurin@17 / apt install openjdk-17-jdk)"
fi

# Android Studio
STUDIO_FOUND=false
if [[ "$OS_NAME" == "Darwin" ]]; then
  [[ -d "/Applications/Android Studio.app" ]] && STUDIO_FOUND=true
  if [[ "$STUDIO_FOUND" == false ]]; then
    install_pkg "android-studio" "" "Android Studio" "true" || true
    [[ -d "/Applications/Android Studio.app" ]] && STUDIO_FOUND=true
  fi
else
  command -v android-studio >/dev/null 2>&1 || [[ -d "/opt/android-studio" || -d "${HOME}/android-studio" ]] && STUDIO_FOUND=true
  if [[ "$STUDIO_FOUND" == false ]]; then
    log_step "MANUAL" "Install Android Studio from https://developer.android.com/studio (or snap install android-studio --classic)"
  fi
fi
if [[ "$STUDIO_FOUND" == true ]]; then
  log_step "PASS" "Android Studio installed"
  add_doctor "Android Studio" "PASS" "Installed"
else
  add_doctor "Android Studio" "FAIL" "Missing (brew install --cask android-studio / developer.android.com/studio)"
fi

# Android SDK / adb / emulator
if [[ "$OS_NAME" == "Darwin" ]]; then
  DEFAULT_SDK="${HOME}/Library/Android/sdk"
else
  DEFAULT_SDK="${HOME}/Android/Sdk"
fi
ANDROID_SDK_DIR="${ANDROID_HOME:-$DEFAULT_SDK}"
ADB_BIN="$(command -v adb 2>/dev/null || true)"
[[ -z "$ADB_BIN" && -x "$ANDROID_SDK_DIR/platform-tools/adb" ]] && ADB_BIN="$ANDROID_SDK_DIR/platform-tools/adb"
EMU_BIN="$(command -v emulator 2>/dev/null || true)"
[[ -z "$EMU_BIN" && -x "$ANDROID_SDK_DIR/emulator/emulator" ]] && EMU_BIN="$ANDROID_SDK_DIR/emulator/emulator"

if [[ -d "$ANDROID_SDK_DIR" && -n "$ADB_BIN" && -n "$EMU_BIN" ]]; then
  ENV_NOTE="ANDROID_HOME set"
  [[ -z "${ANDROID_HOME:-}" ]] && ENV_NOTE="Export ANDROID_HOME=$ANDROID_SDK_DIR"
  log_step "PASS" "Android SDK + adb + emulator ready ($ENV_NOTE)"
  if [[ -n "${ANDROID_HOME:-}" ]]; then
    add_doctor "Android SDK/adb" "PASS" "$ANDROID_SDK_DIR"
  else
    add_doctor "Android SDK/adb" "WARN" "$ANDROID_SDK_DIR ($ENV_NOTE)"
  fi
else
  log_step "WARN" "Android SDK/adb/emulator incomplete at $ANDROID_SDK_DIR. Open Android Studio -> SDK Manager -> Platform-Tools & Emulator."
  add_doctor "Android SDK/adb" "FAIL" "Open Android Studio SDK Manager (platform-tools + emulator)"
fi

# AVD check
AVD_DIR="${HOME}/.android/avd"
AVD_NAMES=""
if [[ -d "$AVD_DIR" ]]; then
  AVD_NAMES="$(find "$AVD_DIR" -maxdepth 1 -type d -name '*.avd' -exec basename {} .avd \; 2>/dev/null | tr '\n' ',' | sed 's/,$//' || true)"
fi
if [[ -n "$AVD_NAMES" ]]; then
  log_step "PASS" "Android AVD(s) ready: $AVD_NAMES"
  add_doctor "Android AVD" "PASS" "$AVD_NAMES"
else
  log_step "WARN" "No AVD found. 1-step fix: Android Studio -> Device Manager -> Create Virtual Device (Pixel 7, API 34/35)."
  add_doctor "Android AVD" "FAIL" "Create Pixel_7 in Android Studio Device Manager"
fi

# EAS CLI + Auth
if ! command -v eas >/dev/null 2>&1; then
  install_npm_global "eas-cli" "eas" || true
fi
if command -v eas >/dev/null 2>&1; then
  EAS_PATH="$(command -v eas)"
  log_step "PASS" "eas installed ($EAS_PATH)"
  add_doctor "EAS CLI" "PASS" "$EAS_PATH"

  EXPO_STATE="${HOME}/.expo/state.json"
  EAS_AUTHED=false
  if [[ -f "$EXPO_STATE" ]] && grep -q '"sessionSecret"' "$EXPO_STATE" 2>/dev/null; then
    EAS_AUTHED=true
  elif [[ "$DRY_RUN" == false ]] && eas whoami >/dev/null 2>&1; then
    EAS_AUTHED=true
  fi

  if [[ "$EAS_AUTHED" == true ]]; then
    log_step "PASS" "Expo/EAS authenticated"
    add_doctor "EAS Auth" "PASS" "Authenticated"
  else
    log_step "WARN" "Not logged in to Expo/EAS. Run: eas login"
    add_doctor "EAS Auth" "WARN" "Run: eas login"
  fi
else
  log_step "WARN" "eas not installed. Fallback: npm install -g eas-cli"
  add_doctor "EAS CLI" "FAIL" "Missing (npm install -g eas-cli)"
  add_doctor "EAS Auth" "FAIL" "eas-cli missing"
fi

# ---------------------------------------------------------------------------
# 4. Cloud / Hosting & Optional AI CLIs
# ---------------------------------------------------------------------------
section "4. Cloud / Hosting & Optional AI CLIs"

if ! command -v wrangler >/dev/null 2>&1; then
  install_npm_global "wrangler" "wrangler" || true
fi
if command -v wrangler >/dev/null 2>&1; then
  WRANGLER_PATH="$(command -v wrangler)"
  log_step "PASS" "wrangler installed ($WRANGLER_PATH)"
  add_doctor "Wrangler CLI" "PASS" "$WRANGLER_PATH"

  WRANGLER_AUTHED=false
  [[ -n "${CLOUDFLARE_API_TOKEN:-}" ]] && WRANGLER_AUTHED=true
  for cfg in \
    "${HOME}/Library/Preferences/.wrangler/config/default.toml" \
    "${HOME}/.config/.wrangler/config/default.toml" \
    "${HOME}/.wrangler/config/default.toml"; do
    if [[ -f "$cfg" ]] && grep -q 'oauth_token' "$cfg" 2>/dev/null; then
      WRANGLER_AUTHED=true
      break
    fi
  done

  if [[ "$WRANGLER_AUTHED" == true ]]; then
    log_step "PASS" "Cloudflare Wrangler auth detected"
    add_doctor "Wrangler Auth" "PASS" "Authenticated"
  else
    log_step "WARN" "Wrangler not authenticated. Run: wrangler login"
    add_doctor "Wrangler Auth" "WARN" "Run: wrangler login"
  fi
else
  log_step "WARN" "wrangler not installed. Fallback: npm install -g wrangler"
  add_doctor "Wrangler CLI" "FAIL" "Missing (npm install -g wrangler)"
  add_doctor "Wrangler Auth" "FAIL" "wrangler missing"
fi

if [[ "$INCLUDE_VERCEL" == true ]] && ! command -v vercel >/dev/null 2>&1; then
  install_npm_global "vercel" "vercel" || true
fi
if command -v vercel >/dev/null 2>&1; then
  log_step "PASS" "vercel installed ($(command -v vercel))"
  add_doctor "Vercel CLI (opt)" "PASS" "$(command -v vercel)"
else
  log_step "SKIP" "Optional vercel CLI skipped (pass --include-vercel to install)."
  add_doctor "Vercel CLI (opt)" "SKIP" "Optional (--include-vercel)"
fi

if [[ "$INCLUDE_COPILOT" == true ]] && ! command -v copilot >/dev/null 2>&1; then
  install_npm_global "@github/copilot" "copilot" || true
fi
if command -v copilot >/dev/null 2>&1; then
  log_step "PASS" "copilot installed ($(command -v copilot))"
  add_doctor "Copilot CLI (opt)" "PASS" "$(command -v copilot)"
else
  log_step "SKIP" "Optional @github/copilot skipped (pass --include-copilot to install)."
  add_doctor "Copilot CLI (opt)" "SKIP" "Optional (--include-copilot)"
fi

# ---------------------------------------------------------------------------
# 5. AI Agent MCPs & Plugins (Atlassian, Stitch, Cloudflare)
# ---------------------------------------------------------------------------
section "5. AI Agent MCPs & Plugins (Atlassian, Stitch, Cloudflare)"

check_mcp() {
  local label="$1"
  local dir1="$2"
  local dir2="$3"
  local key="$4"
  local hint="$5"
  local found=false

  [[ -d "$dir1" || -d "$dir2" ]] && found=true
  for cfg in "${HOME}/.gemini/antigravity/mcp_config.json" "${HOME}/.gemini/config/mcp_config.json"; do
    if [[ -f "$cfg" ]] && grep -qi "$key" "$cfg" 2>/dev/null; then
      found=true
    fi
  done

  if [[ "$found" == true ]]; then
    log_step "PASS" "$label detected ($hint)"
    add_doctor "$label" "PASS" "Installed"
  else
    log_step "WARN" "$label not detected locally. $hint"
    add_doctor "$label" "WARN" "$hint"
  fi
}

check_mcp "Atlassian MCP" "${HOME}/.gemini/antigravity/mcp/atlassian" "${HOME}/.gemini/antigravity-ide/mcp/atlassian" "atlassian" "Antigravity Plugins Manager -> Atlassian -> Sign in ($ATLASSIAN_SITE)"
check_mcp "Stitch MCP" "${HOME}/.gemini/config/plugins/stitch" "${HOME}/.gemini/antigravity/mcp/stitch_StitchMCP" "stitch" "Antigravity Plugins Manager -> Stitch -> Sign in"
check_mcp "Cloudflare MCP" "${HOME}/.gemini/config/plugins/cloudflare" "${HOME}/.gemini/antigravity/mcp/cloudflare_cloudflare" "cloudflare" "Antigravity Plugins Manager -> Cloudflare -> Sign in"

echo ""
echo "  Only if using a CLI-only agent (Claude Code / Codex / Copilot CLI):"
echo '    { "mcpServers": { "atlassian": { "command": "npx", "args": ["-y", "mcp-remote", "https://mcp.atlassian.com/v1/sse"] } } }'

# ---------------------------------------------------------------------------
# 6. Workspace Root, .agents/scripts, Repos & .agents/projects.json
# ---------------------------------------------------------------------------
section "6. Workspace & Studio Repositories"

AGENTS_DIR="$WORKSPACE_ROOT/.agents"
SCRIPTS_DIR="$AGENTS_DIR/scripts"
PROJECTS_JSON="$AGENTS_DIR/projects.json"

if [[ ! -d "$WORKSPACE_ROOT" ]]; then
  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would create workspace root: $WORKSPACE_ROOT"
  else
    mkdir -p "$WORKSPACE_ROOT"
    log_step "CREATE" "Created workspace root: $WORKSPACE_ROOT"
  fi
else
  log_step "PASS" "Workspace root exists: $WORKSPACE_ROOT"
fi

if [[ ! -d "$SCRIPTS_DIR" ]]; then
  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would create scripts folder: $SCRIPTS_DIR"
  else
    mkdir -p "$SCRIPTS_DIR"
    log_step "CREATE" "Created scripts folder: $SCRIPTS_DIR"
  fi
fi

if [[ -f "$PROJECTS_JSON" ]]; then
  log_step "PASS" "Existing .agents/projects.json preserved (untouched)."
  add_doctor "projects.json" "PASS" "Exists (preserved)"
else
  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would create $PROJECTS_JSON"
    add_doctor "projects.json" "WARN" "Missing (would create)"
  else
    cat > "$PROJECTS_JSON" <<EOF
{
  "masterRoot": "$WORKSPACE_ROOT",
  "atlassian": {
    "site": "$ATLASSIAN_SITE",
    "cloudId": "$ATLASSIAN_CLOUD_ID"
  },
  "projects": [
    {
      "slug": "dqp",
      "folder": "dqp",
      "junction": "$WORKSPACE_ROOT/dqp",
      "targetPath": "$WORKSPACE_ROOT/dqp",
      "github": "YQ-Web-Studio/discount-quality-products",
      "defaultBranch": "main",
      "projectId": "16c87000-692d-419a-92fa-9d0e0f59e290"
    },
    {
      "slug": "fem-web",
      "folder": "faizan-e-madina-frontend",
      "junction": "$WORKSPACE_ROOT/faizan-e-madina-frontend",
      "targetPath": "$WORKSPACE_ROOT/faizan-e-madina-frontend",
      "github": "YQ-Web-Studio/faizane-madina-frontend",
      "defaultBranch": "main",
      "projectId": "5cc4f615-3759-4460-a7bd-16074b664241"
    },
    {
      "slug": "fem-api",
      "folder": "faizan-e-madina-backend",
      "junction": "$WORKSPACE_ROOT/faizan-e-madina-backend",
      "targetPath": "$WORKSPACE_ROOT/faizan-e-madina-backend",
      "github": "YQ-Web-Studio/faizane-madina-backend",
      "defaultBranch": "main",
      "projectId": null
    },
    {
      "slug": "yqws",
      "folder": "yqwebstudio",
      "junction": "$WORKSPACE_ROOT/yqwebstudio",
      "targetPath": "$WORKSPACE_ROOT/yqwebstudio",
      "github": "YQ-Web-Studio/yqwebstudio",
      "defaultBranch": "main",
      "projectId": "efe16e18-e039-40e2-9ce8-4f3dd99f6f61"
    },
    {
      "slug": "ma-web",
      "folder": "muslim-atlas-website",
      "junction": "$WORKSPACE_ROOT/muslim-atlas-website",
      "targetPath": "$WORKSPACE_ROOT/muslim-atlas-website",
      "github": "Muslim-Atlas/website",
      "defaultBranch": "main",
      "projectId": "bb85488d-4d6a-488e-b5d9-7969e411ae8e"
    },
    {
      "slug": "ma-app",
      "folder": "muslim-atlas-app",
      "junction": "$WORKSPACE_ROOT/muslim-atlas-app",
      "targetPath": "$WORKSPACE_ROOT/muslim-atlas-app",
      "github": "Muslim-Atlas/app",
      "defaultBranch": "main",
      "projectId": null
    }
  ]
}
EOF
    log_step "CREATE" "Created $PROJECTS_JSON"
    add_doctor "projects.json" "PASS" "Created"
  fi
fi

REPOS=(
  "dqp|dqp|YQ-Web-Studio/discount-quality-products|WOOCOMMERCE_URL/KEY/SECRET, STRIPE_*, PAYPAL_*, TURNSTILE_*, RESEND_API_KEY, REVALIDATE_SECRET"
  "fem-web|faizan-e-madina-frontend|YQ-Web-Studio/faizane-madina-frontend|Strapi API URL & frontend public env values (ask Yusuf for .env.development)"
  "fem-api|faizan-e-madina-backend|YQ-Web-Studio/faizane-madina-backend|Strapi APP_KEYS, API_TOKEN_SALT, ADMIN_JWT_SECRET, TRANSFER_TOKEN_SALT, JWT_SECRET, ENCRYPTION_KEY"
  "yqws|yqwebstudio|YQ-Web-Studio/yqwebstudio|Contact/Resend & site env values (ask Yusuf for .env.local)"
  "ma-web|muslim-atlas-website|Muslim-Atlas/website|RESEND_API_KEY, WAITLIST_EMAIL_TO"
  "ma-app|muslim-atlas-app|Muslim-Atlas/app|EXPO_PUBLIC_FIREBASE_*, EXPO_PUBLIC_GOOGLE_PLACES_API_KEY, EXPO_PUBLIC_QURAN_PROXY_URL, EXPO_PUBLIC_MAPBOX_ACCESS_TOKEN, RNMAPBOX_MAPS_DOWNLOAD_TOKEN"
)

PRESENT_COUNT=0
NEWLY_CLONED=""

for entry in "${REPOS[@]}"; do
  IFS='|' read -r slug folder gh_repo secrets <<< "$entry"
  repo_path="$WORKSPACE_ROOT/$folder"

  if [[ -e "$repo_path" ]]; then
    log_step "PASS" "$slug -> $repo_path (existing, preserved)"
    PRESENT_COUNT=$((PRESENT_COUNT + 1))
    continue
  fi

  if [[ "$GH_AUTHED" == true ]] && gh repo view "$gh_repo" --json name >/dev/null 2>&1; then
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "$slug -> Would clone $gh_repo into $repo_path"
    else
      log_step "CLONE" "$slug -> Cloning $gh_repo..."
      if gh repo clone "$gh_repo" "$repo_path"; then
        NEWLY_CLONED="$NEWLY_CLONED $slug "
        PRESENT_COUNT=$((PRESENT_COUNT + 1))
        log_step "PASS" "$slug -> Cloned to $repo_path"
      else
        log_step "WARN" "$slug -> Clone failed for $gh_repo"
      fi
    fi
  else
    log_step "SKIP" "$slug -> Not present and not accessible via gh ($gh_repo); ask Yusuf for GitHub access."
  fi
done

if [[ "$PRESENT_COUNT" -eq 6 ]]; then
  add_doctor "Repositories" "PASS" "$PRESENT_COUNT/6 present in workspace"
elif [[ "$PRESENT_COUNT" -gt 0 ]]; then
  add_doctor "Repositories" "WARN" "$PRESENT_COUNT/6 present in workspace"
else
  add_doctor "Repositories" "FAIL" "0/6 present in workspace"
fi

# ---------------------------------------------------------------------------
# 7. Dependencies (New Clones Only) & Safe .env.local Setup
# ---------------------------------------------------------------------------
section "7. Dependencies & Safe .env.local Setup"

SECRETS_REPORT=()

for entry in "${REPOS[@]}"; do
  IFS='|' read -r slug folder gh_repo secrets <<< "$entry"
  repo_path="$WORKSPACE_ROOT/$folder"
  [[ -e "$repo_path" ]] || continue

  if [[ "$NEWLY_CLONED" == *" $slug "* && -f "$repo_path/package.json" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "$slug -> Would run npm install in $repo_path"
    elif [[ "$SKIP_INSTALL" == true ]]; then
      log_step "SKIP" "$slug -> Skipped npm install (--skip-install set)"
    else
      log_step "NPM" "$slug -> Running npm install..."
      (cd "$repo_path" && npm install) || log_step "WARN" "$slug -> npm install failed"
    fi
  fi

  if [[ -f "$repo_path/.env.local" ]]; then
    log_step "PASS" "$slug -> .env.local already exists (untouched)"
  elif [[ -f "$repo_path/.env" ]]; then
    log_step "PASS" "$slug -> .env already exists (untouched)"
  else
    template=""
    for cand in ".env.example" ".env.local.example" ".env.production.sample"; do
      if [[ -f "$repo_path/$cand" ]]; then
        template="$cand"
        break
      fi
    done

    if [[ -n "$template" ]]; then
      if [[ "$DRY_RUN" == true ]]; then
        log_step "DRY-RUN" "$slug -> Would copy $template -> .env.local"
      else
        cp "$repo_path/$template" "$repo_path/.env.local"
        log_step "CREATE" "$slug -> Created .env.local from $template"
      fi
    else
      log_step "INFO" "$slug -> No .env.local or template found; ask Yusuf if secrets are needed."
    fi
    SECRETS_REPORT+=("    - $slug: $secrets")
  fi
done

if [[ ${#SECRETS_REPORT[@]} -gt 0 ]]; then
  echo ""
  echo "  Secrets to request from Yusuf (never commit .env* files):"
  for line in "${SECRETS_REPORT[@]}"; do
    echo "$line"
  done
fi

# ---------------------------------------------------------------------------
# 8. Sync AI Skills -> $HOME/.gemini/config/skills/
# ---------------------------------------------------------------------------
section "8. AI Skills Sync"

TARGET_SKILLS_ROOT="${HOME}/.gemini/config/skills"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILLS_SOURCE=""

for cand in \
  "$SCRIPT_DIR/../skills" \
  "$WORKSPACE_ROOT/.github/.agents/skills" \
  "$WORKSPACE_ROOT/yqws-dot-github/.agents/skills"; do
  if [[ -d "$cand" ]]; then
    SKILLS_SOURCE="$cand"
    break
  fi
done

if [[ -z "$SKILLS_SOURCE" && "$DRY_RUN" == false ]] && command -v git >/dev/null 2>&1; then
  TMP_ORG_DIR="${TMPDIR:-/tmp}/yqws-dot-github-skills"
  if [[ -d "$TMP_ORG_DIR/.git" ]]; then
    git -C "$TMP_ORG_DIR" pull --ff-only --quiet 2>/dev/null || true
  elif [[ "$GH_AUTHED" == true ]]; then
    rm -rf "$TMP_ORG_DIR"
    gh repo clone "YQ-Web-Studio/.github" "$TMP_ORG_DIR" -- --depth 1 --quiet 2>/dev/null || true
  else
    rm -rf "$TMP_ORG_DIR"
    git clone --depth 1 --quiet "https://github.com/YQ-Web-Studio/.github.git" "$TMP_ORG_DIR" 2>/dev/null || true
  fi
  if [[ -d "$TMP_ORG_DIR/.agents/skills" ]]; then
    SKILLS_SOURCE="$TMP_ORG_DIR/.agents/skills"
  fi
fi

if [[ ! -d "$TARGET_SKILLS_ROOT" ]]; then
  if [[ "$DRY_RUN" == true ]]; then
    log_step "DRY-RUN" "Would create skills directory: $TARGET_SKILLS_ROOT"
  else
    mkdir -p "$TARGET_SKILLS_ROOT"
  fi
fi

SKILLS_INSTALLED=0
for skill in onboard automated-pr-creator pr-autopilot; do
  dest_dir="$TARGET_SKILLS_ROOT/$skill"
  if [[ -n "$SKILLS_SOURCE" && -d "$SKILLS_SOURCE/$skill" ]]; then
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "Would sync skill '$skill' -> $dest_dir"
      [[ -f "$dest_dir/SKILL.md" ]] && SKILLS_INSTALLED=$((SKILLS_INSTALLED + 1))
    else
      mkdir -p "$dest_dir"
      cp -R "$SKILLS_SOURCE/$skill/"* "$dest_dir/"
      log_step "SYNC" "Synced '$skill' -> $dest_dir"
      SKILLS_INSTALLED=$((SKILLS_INSTALLED + 1))
    fi
  elif [[ -f "$dest_dir/SKILL.md" ]]; then
    log_step "PASS" "Skill '$skill' already present in $dest_dir"
    SKILLS_INSTALLED=$((SKILLS_INSTALLED + 1))
  else
    if [[ "$DRY_RUN" == true ]]; then
      log_step "DRY-RUN" "Would fetch & sync '$skill' from YQ-Web-Studio/.github/.agents/skills/"
    else
      log_step "WARN" "Skill '$skill' not found in YQ-Web-Studio/.github/.agents/skills/ yet."
    fi
  fi
done

if [[ "$SKILLS_INSTALLED" -eq 3 ]]; then
  add_doctor "AI Skills" "PASS" "$SKILLS_INSTALLED/3 installed (onboard, automated-pr-creator, pr-autopilot)"
elif [[ "$SKILLS_INSTALLED" -gt 0 ]]; then
  add_doctor "AI Skills" "WARN" "$SKILLS_INSTALLED/3 installed in $TARGET_SKILLS_ROOT"
else
  add_doctor "AI Skills" "FAIL" "0/3 installed in $TARGET_SKILLS_ROOT"
fi

# ---------------------------------------------------------------------------
# 9. Doctor Readiness Table & End-to-End Pipeline Summary
# ---------------------------------------------------------------------------
section "Doctor Readiness Table"
printf '  %-21s | %-4s | %s\n' "Check" "Stat" "Detail"
printf '  %-21s-+-%-4s-+-%s\n' "---------------------" "----" "----------------------------------------"
for row in "${DOCTOR_LINES[@]}"; do
  printf '  %s\n' "$row"
done

printf '\nEnd-to-End Ticket Pipeline Ready Check:\n'
printf '  Jira Ticket (Atlassian MCP) -> Code + Tests -> Web (Playwright) / Mobile (AVD + adb) Screenshots\n'
printf '  -> automated-pr-creator -> pr-autopilot -> Jira Code Review\n'
printf '\nNext Step -> Start Confluence ENG Lesson 1 (YQ Web Studio Learning Path):\n'
printf '  %s\n\n' "$CONFLUENCE_URL"
