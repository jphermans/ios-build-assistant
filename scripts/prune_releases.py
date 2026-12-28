#!/usr/bin/env python3
"""Prune old GitHub Releases for the iOS Build Assistant repository.

Retention policy (stable over time because it counts git tags, which are kept):
  * Every Nth release in version order (default: every 10th tag, 1-based,
    starting at the oldest tag such as v0.1.1), and
  * the latest M releases (default: 5 newest tags with a published release).

The script only deletes GitHub *release entries* (and their assets such as the
DMG). The git tags are never touched, so the numbering stays the same on later
runs even after older releases are gone.

Usage:
  python3 scripts/prune_releases.py            # dry run: print what would be kept/deleted
  python3 scripts/prune_releases.py --apply    # delete the releases not kept
  python3 scripts/prune_releases.py --every 10 --latest 5 --repo owner/name --apply
"""

import argparse
import json
import re
import subprocess
import sys


def run(cmd, **kw):
    return subprocess.run(cmd, check=True, text=True, capture_output=True, **kw).stdout


def detect_repo():
    url = run(["git", "remote", "get-url", "origin"]).strip()
    m = re.search(r"github\.com[:/]([^/]+/[^/.]+?)(?:\.git)?$", url)
    if not m:
        sys.exit(f"Could not detect GitHub repo from origin URL: {url!r}; pass --repo")
    return m.group(1)


def version_key(tag):
    nums = re.findall(r"\d+", tag)
    return tuple(int(n) for n in nums) if nums else (0,)


def all_tags(repo):
    out = run(["gh", "api", "--paginate", f"repos/{repo}/tags", "--jq", ".[].name"])
    tags = sorted({t.strip() for t in out.splitlines() if re.match(r"^v\d", t.strip())}, key=version_key)
    return tags


def all_releases(repo):
    out = run(["gh", "api", "--paginate", f"repos/{repo}/releases"])
    # gh --paginate concatenates JSON arrays; parse each array chunk safely.
    releases, dec, idx = [], json.JSONDecoder(), 0
    text = out.strip()
    while idx < len(text):
        while idx < len(text) and text[idx] in " \n\r\t":
            idx += 1
        if idx >= len(text):
            break
        chunk, end = dec.raw_decode(text, idx)
        releases.extend(chunk)
        idx = end
    return releases


def main():
    ap = argparse.ArgumentParser(description="Keep every Nth GitHub release plus the latest M.")
    ap.add_argument("--repo", default=None, help="owner/name (default: from git origin)")
    ap.add_argument("--every", type=int, default=10, help="keep every Nth release in version order (default 10)")
    ap.add_argument("--latest", type=int, default=5, help="always keep the latest M releases (default 5)")
    ap.add_argument("--apply", action="store_true", help="actually delete; without it, dry run only")
    args = ap.parse_args()

    repo = args.repo or detect_repo()
    tags = all_tags(repo)
    releases = all_releases(repo)
    by_tag = {r["tag_name"]: r for r in releases}

    total = len(tags)
    keep = set()
    for i in range(1, total + 1):
        if args.every > 0 and i % args.every == 0:
            keep.add(i)
    for i in range(max(1, total - args.latest + 1), total + 1):
        keep.add(i)

    to_delete = []
    print(f"repo={repo} tags={total} releases={len(releases)} keep={len(keep)}")
    for i, tag in enumerate(tags, 1):
        rel = by_tag.get(tag)
        if rel is None:
            continue
        status = "KEEP" if i in keep else "delete"
        reason = ""
        if i in keep:
            reason = "latest" if i > total - args.latest else f"#{i} every {args.every}th"
        print(f"{i:4d}  {tag:<10}  {status:<6}  {reason}")
        if status == "delete":
            to_delete.append(rel)

    print(f"\n{len(to_delete)} release(s) {'to delete' if not args.apply else 'deleted'}; git tags are kept.")
    if not args.apply:
        print("Dry run only. Re-run with --apply to delete.")
        return

    for rel in to_delete:
        subprocess.run(["gh", "api", "-X", "DELETE", f"repos/{repo}/releases/{rel['id']}"], check=True)
        print(f"deleted {rel['tag_name']}")
    print("Done.")


if __name__ == "__main__":
    main()
