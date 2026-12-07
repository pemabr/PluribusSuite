# Pluribus Free-Tier Automation, CI Quality Gate & CurseForge Setup Guide

This repository includes five coordinated GitHub Actions workflows designed specifically for an **addon-only repository** (all 11 `Pluribus*` addon directories + `tools/` Python DB/NavMesh generators + `.github/` + `scripts/gemini-agent/` + `curseforge-projects.json` + `.pkgmeta`, no web server required). Automated bug-fixing and paid-token escalation are intentionally disabled — all code fixes are authored by developers while automation handles triage, periodic bug/optimization discovery, testing, and CurseForge releases:

1. **`gemini-issue-triage.yml`** — Runs whenever an issue is opened, edited, reopened, or commented on. Uses free-tier **`gemini-3.1-flash-lite`** to classify type (`type:*`), importance (`priority:*`), complexity (`complexity:1..5`), and affected addon (`addon:Pluribus*`). If critical info is missing (such as a `/plberrors` Lua stack trace or reproduction steps), it asks the reporter in their language and labels `status:needs-info`. When actionable, it marks `status:triaged` for developer review.
2. **`gemini-continuous-audit.yml`** — Runs 36 times/day (every 40 minutes) and on manual dispatch using free-tier models to rotate through all **12 × 3** combinations (all 11 individual `Pluribus*` plugins + 1 whole-suite `WholeSuite` cross-addon pass × 3 focus modes: `bugs`, `performance`, `enhancements`), run headless WoW 1.60.1 simulator telemetry, skip unchanged files per focus via SHA-256 memory, and open uncapped, strictly deduplicated GitHub issues (`source:auto-audit`, `status:triaged`) without modifying repository code.
3. **`ci-quality-gate.yml`** — Runs `test:curseforge`, `test:wow`, and `npm test` on pushes and pull requests. If any check fails on `main`, it automatically opens or updates a `source:ci-failure` issue (`status:triaged`) with full failure context. When all checks pass on `main`, it auto-closes any open CI failure issue and deploys addon code changes to CurseForge (bumping the next `beta` version, tagging `main`, and triggering `release-curseforge.yml`). On `main` pushes whose commit message(s) describe resolving an issue, a parallel `verify-issue-resolution` job inspects the diff and CI status (free tier only) and either closes verified issues as `completed` or leaves them open with a comment explaining why not.
4. **`db-update-release.yml`** — Single-branch (`main`) DB/NavMesh automation! Whenever you regenerate `PluribusDB/` or `PluribusNavigation/Data/ExtractedNavMesh.lua` locally on your PC and push to `main`, this workflow automatically validates all 11 TOCs, smart-bumps to the next `beta` pre-release, tags `main`, and triggers CurseForge upload for ONLY the updated DB/Navigation project(s).
5. **`publish-stable-release.yml`** — Manual one-click stable release publisher (**Actions -> Publish Stable Release -> Run workflow**). Graduates the current beta (or bumps `patch` / `minor` / `major` / explicit `X.Y.Z`), updates all 11 `Pluribus*/*.toc` manifests, flips `PLURIBUS_RELEASE_CHANNEL = "release"` in `PluribusCore/Core/Constants.lua` so in-game guild/party version broadcasting (`PLURIBUS_IS_RELEASE = true`) is turned **ON**, runs the full CI verification suite, commits & tags `vX.Y.Z`, and triggers `release-curseforge.yml` for CurseForge `release` + official GitHub Release.
6. **`release-curseforge.yml`** — Packages clean per-addon ZIP archives (`PluribusCore-v….zip`, `PluribusNavigation-v….zip`, `PluribusDB-v….zip`, etc. + combined `PluribusSuite-v….zip`), generates Markdown release notes with free-tier Flash-Lite, and routes each addon ZIP to its exact CurseForge Project ID:
   - **`alpha` & `beta` pre-releases**: Upload **only the addons that actually changed** directly to their matching CurseForge projects (`alpha` / `beta`) + GitHub Pre-release automatically with zero waiting.
   - **Stable `release` builds**: Pause on the **`curseforge-release`** GitHub Environment until **you click Approve and deploy**, then upload all configured addon projects as `release` + publish the official GitHub Release.

---

## Smart Versioning, Release Channels & Version Broadcasting

| Channel | Tag Format | When Used | In-Game Version Broadcast (`PLURIBUS_IS_RELEASE`) | Deployment |
| :--- | :--- | :--- | :---: | :--- |
| **`alpha`** | `vX.Y.Z-alpha.N` | Early previews or manual alpha dispatches | **Disabled** (never triggers guild "outdated" alerts) | Automatic CurseForge Alpha + GitHub Pre-release (changed addons only) |
| **`beta`** | `vX.Y.Z-beta.N` | Passing `main` pushes (`ci-quality-gate.yml`) and local DB/NavMesh pushes (`db-update-release.yml`) | **Disabled** (never triggers guild "outdated" alerts) | Automatic CurseForge Beta + GitHub Pre-release (changed addons only) |
| **`release`** | `vX.Y.Z` | Official stable release tags (`vX.Y.Z`) | **Enabled** (official guild version checks active) | **Waits for your manual approval** in GitHub Actions (all addon projects) |

**Smart monotonic numbering progression example:**
`2.2.0` -> `2.2.1-alpha.1` -> `2.2.1-alpha.2` -> `2.3.0-alpha.1` *(minor feature)* -> `2.3.0-beta.1` -> `2.3.0-beta.2` -> `2.3.0` *(stable release)*.

---

## Step-by-Step Setup

### 1. Push the Addon Suite, Python Generators & Workflows to GitHub (`main` branch only)
Include these folders/files in your GitHub repository:
- All 11 addon folders (`PluribusCore/` through `PluribusTooltips/`)
- `tools/` (Python DB & NavMesh generator scripts + `push_local_db.py`)
- `.github/workflows/` (`gemini-issue-triage.yml`, `gemini-continuous-audit.yml`, `ci-quality-gate.yml`, `db-update-release.yml`, `release-curseforge.yml`)
- `scripts/gemini-agent/`
- `curseforge-projects.json`
- `.pkgmeta`

### 2. Enable GitHub Actions Write Permissions
Go to **Settings -> Actions -> General -> Workflow permissions**:
- Select **Read and write permissions**
- Click **Save**

### 3. Create the `curseforge-release` Approval Gate (Required for Stable Releases!)
Go to **Settings -> Environments -> New environment**:
1. Name it exactly: **`curseforge-release`**
2. Check **Required reviewers** and add **your own GitHub username**
3. Click **Save protection rules**

Now `alpha` and `beta` builds deploy automatically without bothering you, while every stable **`release`** pauses right before CurseForge/GitHub upload and notifies you to review the changelog/ZIPs and click **Approve and deploy** (or Reject).

### 4. Add Required Repository Secrets
Go to **Settings -> Secrets and variables -> Actions -> Secrets -> New repository secret**:

| Secret Name | Where to Get It |
| :--- | :--- |
| `GEMINI_API_KEY` | Create a free API key at [Google AI Studio](https://aistudio.google.com/apikey) |
| `CURSEFORGE_API_TOKEN` | Create a Packaging / Upload API Token in [CurseForge Author Account Settings](https://authors.curseforge.com/#/account/api-tokens) |

### 5. Map Each Addon to Its Own CurseForge Project
Each of the 11 `Pluribus*` addons is packaged into its own clean ZIP (`PluribusCore-v….zip`, `PluribusEconomy-v….zip`, `PluribusRaid-v….zip`, etc.) and routed directly to its own CurseForge project. On `alpha`/`beta` pre-releases, **only the addons that actually changed** are uploaded; on stable `release` builds, all configured addon projects are uploaded together.

Fill in the numeric CurseForge Project ID for each addon using **any one** of these 3 methods (highest priority wins):
1. **Edit `curseforge-projects.json`** in the repo root *(easiest — fill in your 11 IDs and leave `PluribusSuite` blank)*.
2. **Or set GitHub Variable `CURSEFORGE_PROJECTS_JSON`** *(Settings -> Secrets and variables -> Actions -> Variables)*:
   ```json
   {"PluribusCore":111111,"PluribusDB":111112,"PluribusEconomy":111113,"PluribusGear":111114,"PluribusGuild":111115,"PluribusHealer":111116,"PluribusInventory":111117,"PluribusLoot":111118,"PluribusNavigation":111119,"PluribusRaid":111120,"PluribusTooltips":111121}
   ```
3. **Or add `## X-Curse-Project-ID: <id>`** to each `Pluribus*/*.toc` file.

Optional Repository Variables:

| Variable Name | Example Value | Description |
| :--- | :--- | :--- |
| `CURSEFORGE_GAME_VERSION_IDS` | `11779` | Comma-separated CurseForge numeric gameVersion IDs (leave blank to auto-detect). |
| `GEMINI_LITE_MODEL` | `gemini-3.1-flash-lite` | Override Tier 1 high-quota free model ID if needed. |
| `GEMINI_STD_MODEL` | `gemini-4-hydrogen` | Override Tier 2 standard free audit model ID. |
| `GEMINI_DEEP_MODEL` | `gemini-4-hydrogen` | Override Tier 3 deep-reasoning free audit model ID. |
| `GEMINI_MODEL_TIERS_JSON` | `{"gemini-3.1-flash-lite":{"tier":1,"rpd":1000,"rpm":15,"tpm":250000,"tpd":1500000}}` | Fine-tune daily/minute free-tier quota limits. |

### 6. Updating `PluribusDB` & NavMesh from Your PC (No Extra Branch Needed!)
Because automation never modifies `PluribusDB/` or `PluribusNavigation/Data/ExtractedNavMesh.lua`, you can stay directly on **`main`** with zero merge conflicts:

1. Pull the latest `tools/*.py` scripts & addon code:
   ```bash
   git pull --rebase origin main
   ```
2. Run your local Python DB / NavMesh generator scripts against your WoW game files.
3. Push your rebuilt DB/NavMesh straight to `main` with one command:
   ```bash
   python tools/push_local_db.py
   ```
   *(It pulls latest `main` with `--rebase --autostash`, commits ONLY `PluribusDB/` & `ExtractedNavMesh.lua`, and pushes to `main`.)*

`db-update-release.yml` automatically detects the push, validates TOCs, bumps to the next `beta` pre-release, and uploads ONLY `PluribusDB` (and `PluribusNavigation` if NavMesh changed) to their CurseForge projects.

### 7. Monitor Your Remaining Free-Tier Token Budget, Code Index & Memory
- Open any run in the **Actions** tab -> **Summary** to view the live table of free-tier requests left (RPD), tokens used/remaining (TPD), percentage left, hours until the 00:00 Pacific Time quota reset, and cumulative tokens saved by the zero-token code index & persistent memory.
- All persistent agent state lives cleanly on the orphan branch `pluribus-ai-state`, keeping your `main` history untouched:
  - `budget.json`: daily/minute free-tier token ledger and audit cursor.
  - `code-index.json`: incremental SHA-256 symbol index of all `Pluribus*` Lua modules and `tools/*.py` scripts.
  - `memory.json`: cross-run engineering lessons and SHA-256 hashes of recently audited files so `gemini-continuous-audit.yml` skips unchanged code.
