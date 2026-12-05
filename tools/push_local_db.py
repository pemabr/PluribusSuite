#!/usr/bin/env python3
"""
One-command helper for pushing locally regenerated PluribusDB & NavMesh files straight to `main`.

Because the autonomous Gemini agent is sandbox-blocked from ever modifying `PluribusDB/`
or `PluribusNavigation/Data/ExtractedNavMesh.lua`, rebasing onto `origin/main` has zero
merge conflicts and triggers automatic beta packaging & per-addon CurseForge routing!

Usage:
    python tools/push_local_db.py
    python tools/push_local_db.py -m "Rebuild NavMesh for Warcraft Forever 1.60.1"
"""

import argparse
import subprocess
import sys

TRACKED_DB_PATHS = [
    "PluribusDB",
    "PluribusNavigation/Data/ExtractedNavMesh.lua",
]


def run(cmd, check=True, capture=False):
    res = subprocess.run(
        cmd,
        check=False,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    if check and res.returncode != 0:
        if capture and res.stderr:
            sys.stderr.write(res.stderr)
        sys.exit(res.returncode)
    return res


def main():
    parser = argparse.ArgumentParser(
        description="Sync latest main and push locally generated PluribusDB / NavMesh updates."
    )
    parser.add_argument(
        "-m",
        "--message",
        default="feat(db): update locally generated PluribusDB and NavMesh",
        help="Commit message",
    )
    parser.add_argument(
        "--branch",
        default="main",
        help="Target branch (default: main)",
    )
    args = parser.parse_args()

    # 1. Refuse to mix unrelated user-staged code edits into an automated DB commit
    already_staged = [
        f for f in run(["git", "diff", "--cached", "--name-only"], capture=True).stdout.splitlines() if f.strip()
    ]
    non_db_staged = [
        f for f in already_staged
        if not (f.startswith("PluribusDB/") or f == "PluribusNavigation/Data/ExtractedNavMesh.lua")
    ]
    if non_db_staged:
        print("Aborted: You currently have other manually staged files in git:")
        for f in non_db_staged:
            print(f"  {f}")
        print("Commit or unstage your own code changes first so they are not mixed into the DB commit.")
        sys.exit(1)

    # 2. Check if there are any local DB/NavMesh changes before touching git history
    status = run(["git", "status", "--porcelain", "--", *TRACKED_DB_PATHS], capture=True).stdout.strip()
    if not status:
        print("No local changes detected in PluribusDB/ or PluribusNavigation/Data/ExtractedNavMesh.lua.")
        print("Tip: Run `git pull --rebase origin main` to fetch the latest tools/*.py generators first.")
        return

    print("Detected locally updated DB/NavMesh files:")
    for line in status.splitlines():
        print(f"  {line}")

    # 3. Pull latest main cleanly (autostash keeps your regenerated DB & any unstaged code edits untouched!)
    print(f"\nPulling latest origin/{args.branch} with --rebase --autostash...")
    run(["git", "pull", "--rebase", "--autostash", "origin", args.branch])

    # 4. Stage ONLY PluribusDB/ (excluding PluribusDB.toc version header) & ExtractedNavMesh.lua
    run(["git", "add", "--", *TRACKED_DB_PATHS])
    run(["git", "reset", "HEAD", "--", "PluribusDB/PluribusDB.toc"], check=False)

    staged = run(["git", "diff", "--cached", "--name-only"], capture=True).stdout.strip()
    if not staged:
        print("Nothing staged to commit after checking PluribusDB/ & ExtractedNavMesh.lua.")
        return

    print(f"\nCommitting & pushing to origin/{args.branch}...")
    run(["git", "commit", "-m", args.message])
    run(["git", "push", "origin", f"HEAD:{args.branch}"])
    print("\nDone! GitHub Actions (db-update-release.yml) will automatically bump to beta, tag, and upload to CurseForge.")


if __name__ == "__main__":
    main()
