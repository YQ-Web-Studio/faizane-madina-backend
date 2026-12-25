---
name: automated-pr-creator
description: >
  MANDATORY: Must ALWAYS be used whenever any Pull Request is created across all repositories.
  Runs test suite, captures behaviour-proving visual evidence via Playwright or emulator showcasing
  the fix or feature, populates the Jira-first detailed PR template with real data, presents Gate 3
  confirmation, and opens the PR via gh pr create. Manual or blank PRs are strictly forbidden.
---

# Automated PR Creator — Enterprise Pull Request Workflow

## Overview
This skill automates the creation of high-signal, bloat-free Pull Requests across all YQ Web Studio repositories. It enforces:
1. **The Mandatory PR Skill Hard-Gate**: Manual, blank, or partially filled PR templates are strictly forbidden.
2. **Jira-First, Detailed Summary Standard**: `## Linked Jira Ticket` comes first, followed by a detailed `## Summary` (`### What Changed` + `### Why / Ticket Context`). Vague 1-line bullets are banned.
3. **Hard-Enforced Visual Evidence**: Real screenshots proving the full behaviour (or updated visual) are mandatory for **ALL** frontend/UI changes. Placeholders are forbidden; capture failures must be diagnosed and fixed before opening the PR. Only pure backend/logic PRs may use `N/A`.
4. **Gate 3 Human Confirmation**: Previews the complete PR payload to the developer before opening.

---

## The Workflow

Whenever you complete a task or are instructed to create, open, or draft a Pull Request, execute these steps in order:

### Step 1: Verify Branch Hygiene & Resolve Jira Context
1. **Mandatory Branch-Off-Main Rule (NEVER branch off another feature branch by default):**
   - Whenever creating a new branch, ALWAYS start from an up-to-date `origin/main`:
     ```bash
     git fetch origin main && git checkout -b <type>/<TICKET>-<slug> origin/main
     ```
   - NEVER run `git checkout -b <new-branch>` while checked out on another feature branch unless the user explicitly requests a stacked PR.
2. Check current branch and verify it only contains commits for this ticket:
   ```bash
   git branch --show-current
   git fetch origin main && git log origin/main..HEAD --oneline
   ```
   - **Stacked-Branch Guard:** If `git log origin/main..HEAD --oneline` includes commits belonging to another ticket or another developer's unmerged branch, **HALT IMMEDIATELY** and rebase only this branch's commits onto `origin/main` (`git rebase --onto origin/main <parent-branch> <current-branch>`) before proceeding.
3. Extract the Jira ticket key matching `[A-Z]+-[0-9]+` (e.g. `DQP-14`, `MA-3`, `FMMS-1`, `YQWS-2`).
4. If no ticket key is found in the branch name, prompt the user for the ticket key before proceeding.
5. Retrieve the ticket's summary and acceptance criteria via Atlassian MCP (`getJiraIssue`) to ensure the PR description reflects the ticket's business intent.

---

### Step 2: Run Verification Tests & Lint/Typecheck
1. Execute the repository's unit/component test suite (`npm test`) and lint/typecheck commands (`npm run lint`, `npm run typecheck` / `tsc --noEmit` as configured).
2. If any test, lint check, or typecheck fails:
   - **HALT IMMEDIATELY**.
   - Report and fix the failures. Do not open a PR with failing checks.
3. Record exact passing metrics (e.g., `12/12 unit/component tests passing`, `lint/typecheck passed`).

---

### Step 3: Capture Visual Evidence (Hard-Enforced for All Frontend/UI Changes)
1. Inspect the branch diff (`git diff --name-only origin/main...HEAD`) and execute the visual evidence capture runner (`npm run pr:evidence` / `node scripts/capture-pr-evidence.mjs`) or run targeted Playwright / mobile emulator capture scripts.
2. **Backend/Logic-Only Exemption:**
   - **ONLY** if the PR touches **zero** frontend, UI, layout, styling, or visual files may you omit screenshots and write:
     `| Backend / Logic change | *N/A (No frontend or visual UI files modified)* |`
3. **Hard-Enforced Screenshot Rule for ALL Frontend/UI Changes:**
   - Every PR with frontend or UI changes **MUST** include real, verified screenshots saved in `.github/pr-evidence/`.
   - **NEVER** allow placeholders (`"pending"`, `"TBD"`, `"screenshots to follow"`, `"scan QR to check"`, `"check the app to see it"`).
   - **Diagnose & Resolve Capture Failures:** If screenshot capture fails (missing Playwright browser, Android emulator GLES/GPU crash, Metro bundler timeout, manifest/port mismatch, dev server failure), you **MUST** diagnose and fix the environment/capture issue before opening the PR:
     - Missing Playwright browser -> install with `npx playwright install chromium`
     - Android emulator GLES / rendering crash -> launch emulator with `-gpu swiftshader_indirect`
     - Metro / Expo dev-client timeout -> configure manifest proxy / verify Metro readiness and port forwarding before capturing
     - Local server / route error -> inspect logs, fix startup/env configuration, and re-run capture
4. **Full Behaviour Showcase Rule:**
   - **Interactive / Behavioural Changes** (modals, drawers, forms, filters, state transitions, error/empty states, toggles, multi-step flows): Screenshots **MUST** show the **full behaviour** across states (e.g., `initial state -> interaction/expanded view -> resulting updated state`), **NOT** just a single static screenshot of the host page where the behaviour is hidden.
   - **Purely Visual Changes** (layout, typography, spacing, colors, responsive views): Screenshots must clearly show the updated visual across the affected viewport(s) (e.g., desktop and mobile).
5. **Commit Screenshots BEFORE Building the PR Body:**
   ```bash
   git add .github/pr-evidence/
   git commit -m "chore(evidence): capture visual proof for PR" || true
   ```
   *(If the repo enforces a commitlint project prefix such as `[DQP]` or `[MA]`, prepend the required prefix.)*
6. **Mandatory Image Formatting & Immutable Raw URL Rule (ALWAYS apply automatically):**
   - GitHub PR descriptions do **NOT** resolve relative paths (`![alt](.github/pr-evidence/...)` -> broken 404).
   - Branch-based raw URLs break with 404 as soon as the PR branch is deleted on merge.
   - **After Step 3.5 commits the screenshots**, resolve the exact repo slug and post-commit 40-char SHA:
     ```bash
     REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
     SHA=$(git rev-parse HEAD)
     ```
   - Format **every** screenshot cell in the `## Visual Evidence` markdown table using this exact HTML `<img>` tag (never relative markdown links):
     ```html
     <img src="https://raw.githubusercontent.com/<REPO>/<SHA>/.github/pr-evidence/<filename>.png" alt="<Short description>" width="650" />
     ```
   - Verify every `<filename>.png` exists in that commit (`git show --stat HEAD`) and remember that Step 6 pushes the branch **before** `gh pr create` so GitHub renders every image immediately upon PR creation.

---

### Step 4: Assemble 100% Pre-Filled Detailed PR Body
Construct the markdown body using this exact section order (**`## Linked Jira Ticket` FIRST, `## Summary` SECOND**):

```markdown
## Linked Jira Ticket
- Jira: [<TICKET-KEY>](https://yqwebstudio.atlassian.net/browse/<TICKET-KEY>)

## Summary
### What Changed
- `<path/to/file-or-component>`: Exact behaviour added or fixed, UI/API mechanics, and edge cases or guards handled.
- `<path/to/supporting-file-or-test>`: Supporting state, validation, or regression test coverage added.

### Why / Ticket Context
1-2 sentences tying the implementation back to the problem, user need, or acceptance criteria in `<TICKET-KEY>`.

## Visual Evidence
<Output table from Step 3 with immutable commit-SHA raw <img> tags, or backend-only N/A row>

## Test Verification
- [x] Unit / Component Tests: `passed (<count> passed)`
- [x] Lint / Typecheck: `passed`
- [x] E2E / Visual Check: `passed`
```

**Anti-Pattern Ban:**
- **NO vague 1-line bullets** (e.g., `- Updated UI`, `- Fixed issue`, `- Added feature`). Every `### What Changed` item must name specific files/components, exact behaviour added, and edge cases/guards handled.
- Never leave `<!-- comments -->`, empty brackets `- `, placeholder screenshot notes, or unreplaced placeholder tokens in the submitted body.

---

### Step 5: Gate 3 Human Review & Confirmation
Before running `gh pr create`, present the complete payload to the developer:

```markdown
### Pull Request Payload Ready for Review:
- **Title**: `[<PROJECT>] <type>(<scope>): <description> (<TICKET-KEY>)`
- **Branch**: `<current-branch>` -> `main`
- **Visual Evidence**: <Attached immutable raw screenshot URLs or N/A (backend-only)>
- **Test Metric**: <Passed unit/component, lint/typecheck, and E2E/visual summary>

[Display Full PR Body Markdown Here]
```
Ask: *"Would you like me to open this Pull Request?"* and wait for explicit confirmation.

---

### Step 6: Create the Pull Request
Once approved:
1. Push branch to origin:
   ```bash
   git push -u origin <current-branch>
   ```
2. Open the PR via GitHub CLI:
   ```bash
   gh pr create --title "[<PROJECT>] <type>(<scope>): <description> (<TICKET-KEY>)" --body "<BODY_CONTENT>" --base main
   ```
3. Report the live PR URL.

---

### Step 7: Hand Off to Autonomous Review Loop (`pr-autopilot`)
1. Remind the user of the studio policy:
   - **Gate 1 (Automated Review Stack):** `actionlint` + `zizmor` + PR-Agent (`gemini/gemini-flash-latest`) analyzes the PR diff automatically via `YQ-Web-Studio/.github`, followed by on-demand `@coderabbitai review` once CI and PR-Agent are green.
   - **Gate 2 (Lead Review - Yusuf Qureshi):** Final review and squash-merge authorization.
2. **REQUIRED NEXT SKILL:** Immediately invoke **`pr-autopilot`** (`C:\Development\yq-web-studio\.agents\scripts\pr-autopilot.ps1`) against the newly opened PR to watch CI (`wait-ci`), resolve any PR-Agent findings (`wait-pr-agent`), enforce the **`check-merge` conflict/rebase gate** before CodeRabbit and Lead review, run the on-demand CodeRabbit gate (`trigger-coderabbit` + `wait-coderabbit`), request Lead review (`YusufQuresh1`), and transition the linked Jira ticket to `Code Review`.
