---
name: onboard
description: >
  Use when onboarding a new developer, setting up a new machine for YQ Web Studio,
  or when the user types "/onboard", says "Run onboard", or asks how to set up
  tools, Git identity, Playwright, Android/Expo mobile tooling, Wrangler, MCPs,
  repos, .env.local files, or AI skills.
---

# Onboard — Zero-to-Hero Developer Setup

## Overview

Get any new developer from **zero to full-stack & mobile ready-to-ship** in one guided pass so they can hand **any Jira ticket** to their AI agent and ship all the way through tests, web/mobile screenshots, PR creation, and Jira `Code Review`.

**Safety Rules (Non-Negotiable):**
- **NEVER** delete or overwrite existing repositories, Windows NTFS junctions, `node_modules`, `.env.local`, `.env`, or `.agents/projects.json`.
- If the user already has a workspace folder, run `-DryRun` / `--dry-run` first to preview changes safely.

---

## Step 1: Run the Idempotent Bootstrap Script

### Windows (PowerShell)
Locate `.agents/scripts/bootstrap.ps1` (in `C:\Development\yq-web-studio\.agents\scripts\` or a local `YQ-Web-Studio/.github` checkout; if missing, fetch from `https://raw.githubusercontent.com/YQ-Web-Studio/.github/main/.agents/scripts/bootstrap.ps1`).

1. Preview first if a workspace already exists:
   ```powershell
   pwsh -NoProfile -File "C:\Development\yq-web-studio\.agents\scripts\bootstrap.ps1" -DryRun
   ```
2. Apply setup:
   ```powershell
   pwsh -NoProfile -File "C:\Development\yq-web-studio\.agents\scripts\bootstrap.ps1"
   ```
   - Optional flags: `-WorkspaceRoot "<path>"`, `-SkipInstall`, `-IncludeCopilot`, `-IncludeVercel`.
   - If `winget` hits a UAC/elevation prompt, give the user the exact `winget install --id <Id> -e` fallback command to run in an elevated PowerShell.

### macOS / Linux (Bash)
```bash
bash .agents/scripts/bootstrap.sh --dry-run   # preview first
bash .agents/scripts/bootstrap.sh             # apply
```
Optional flags: `--workspace-root <dir>`, `--skip-install`, `--include-copilot`, `--include-vercel`.

---

## Step 2: Verify Every Stack Layer with the User

Walk through any `WARN` or `FAIL` rows from the Doctor Readiness Table:

### 1. Core CLIs, Git Identity & GitHub
- Confirm `git config --global user.name` and `user.email` are set (so commits never fail).
- Confirm `gh auth status` succeeds; if logged out, run `gh auth login --web`.
- If any repo was skipped, tell the developer to ask **Yusuf** for a GitHub org/repo invite.

### 2. Web PR Visual Evidence (Playwright + Chromium)
- Required for **DQP**, **Faizan-e-Madina**, and **YQWS** PR screenshots (`automated-pr-creator`).
- If Chromium is missing, run: `npx playwright install chromium`.

### 3. Mobile / Muslim Atlas Stack (Expo + Android)
- **JDK 17+** (`EclipseAdoptium.Temurin.17.JDK` / `temurin@17`)
- **Android Studio** + `ANDROID_HOME` + `platform-tools` (`adb`) + `emulator`
- **Android AVD (e.g. `Pixel_7`):** If none exists, create one in **Android Studio -> Device Manager -> Create Virtual Device** (or `avdmanager create avd -n Pixel_7 -k "system-images;android-35;google_apis;x86_64" -d pixel_7`).
  - **Intel/Windows Tip:** If emulator rendering freezes or crashes, launch with `emulator -avd Pixel_7 -gpu swiftshader_indirect`.
- **Expo / EAS CLI:** Confirm `eas whoami` works; if logged out, run `eas login`.

### 4. Cloud / Hosting CLIs
- **Cloudflare (`wrangler`):** Confirm `wrangler whoami` works; if logged out, run `wrangler login`.
- **Optional:** `vercel` CLI (`npm i -g vercel`) and `@github/copilot` CLI (`npm i -g @github/copilot`).

### 5. AI Agent MCPs & Plugins
Confirm the developer's agent has these MCPs signed in (via **Antigravity -> Plugins Manager**):
- **Atlassian MCP** (Jira + Confluence) -> Authorize `https://yqwebstudio.atlassian.net` (`cloudId`: `28d4c972-e577-4ff2-b3b0-4590408ed2a5`).
- **Stitch MCP** (UI design) -> Sign in via Plugins Manager.
- **Cloudflare MCP** (Workers / D1 / R2 / Pages) -> Sign in via Plugins Manager.
- *(Only if using a CLI-only agent like Claude Code / Codex / Copilot CLI, provide the `npx -y mcp-remote https://mcp.atlassian.com/v1/sse` JSON snippet.)*

### 6. Secrets Handoff Checklist
- Bootstrap copies `.env.example` / `.env.local.example` / `.env.production.sample` -> `.env.local` only when missing.
- Remind the developer: **NEVER commit `.env*` files**, and ask **Yusuf** for the real values listed in the script output for the repo they are working on.

---

## Step 3: Confirm End-to-End Ticket Pipeline & Open Lesson 1

Confirm all 3 studio skills (`onboard`, `automated-pr-creator`, `pr-autopilot`) are present in `~/.gemini/config/skills/` and that the developer's agent can execute the full lifecycle:

1. **Pick up Jira ticket** via Atlassian MCP (`getJiraIssue`)
2. **Implement & test** cleanly on a fresh branch off `origin/main`
3. **Capture PR visual evidence** (Playwright Chromium for web; `adb` / AVD emulator for mobile)
4. **Open PR** with `automated-pr-creator`
5. **Autopilot to merge-ready** with `pr-autopilot` (CI + PR-Agent + CodeRabbit + Lead review + Jira `Code Review` transition)

Direct the developer straight to **Confluence ENG Lesson 1**:
- **YQ Web Studio Engineering Learning Path:** https://yqwebstudio.atlassian.net/wiki/spaces/ENG/pages/1507438
