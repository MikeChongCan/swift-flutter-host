#!/usr/bin/env python3
"""Remove old Actions caches whose source branch no longer exists."""
from datetime import datetime, timedelta, timezone
import json
import os
import subprocess


# GitHub already evicts unused entries after a week.
OUTDATED_AFTER = timedelta(days=1)


class GitHubAPI:
    def __init__(self):
        self.base = "repos/" + os.environ["GITHUB_REPOSITORY"]

    def repository_info(self):
        return json.loads(subprocess.check_output(["gh", "api", self.base]))

    def pages(self, endpoint):
        return json.loads(subprocess.check_output([
            "gh", "api", "--paginate", "--slurp", self.base + endpoint + "?per_page=100"
        ]))

    def branches(self):
        return {"refs/heads/" + row["name"] for page in self.pages("/branches") for row in page}

    def caches(self):
        return [row for page in self.pages("/actions/caches") for row in page["actions_caches"]]

    def delete_cache(self, cache_id):
        subprocess.run(["gh", "api", "-X", "DELETE", self.base + f"/actions/caches/{cache_id}"], check=True)
        return True


def accessed_at(cache):
    value = cache.get("last_accessed_at") or cache.get("created_at")
    if not isinstance(value, str):
        return None
    try:
        result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return result if result.tzinfo is not None else None


def cache_size(cache):
    size = cache.get("size_in_bytes", 0)
    return size if type(size) is int and size >= 0 else 0


def is_old_deleted_branch_cache(cache, live_refs, default_ref, cutoff):
    if not isinstance(cache, dict):
        return False
    ref = cache.get("ref")
    if (not isinstance(ref, str) or not ref.startswith("refs/heads/")
            or ref in live_refs or ref == default_ref):
        return False
    timestamp = accessed_at(cache)
    cache_id = cache.get("id")
    return timestamp is not None and timestamp < cutoff and type(cache_id) is int and cache_id > 0


def cleanup(api, now=None):
    now = now or datetime.now(timezone.utc)
    if now.tzinfo is None:
        raise ValueError("cleanup time must be timezone-aware")
    first_default = api.repository_info()["default_branch"]
    first_refs = api.branches()
    records = api.caches()
    cutoff = now - OUTDATED_AFTER
    candidates = [
        cache for cache in records
        if is_old_deleted_branch_cache(cache, first_refs, "refs/heads/" + first_default, cutoff)
    ]

    stats = {
        "scanned": len(records),
        "eligible": len(candidates),
        "eligible_bytes": sum(cache_size(cache) for cache in candidates),
        "deleted": 0,
        "deleted_bytes": 0,
        "skipped_recreated": 0,
    }
    if not candidates:
        return stats

    for cache in candidates:
        # Recheck branch state immediately before each delete to protect a
        # branch that was recreated while the cache inventory was being read.
        latest_default = api.repository_info()["default_branch"]
        latest_refs = api.branches()
        protected = latest_refs | {"refs/heads/" + latest_default}
        if cache["ref"] in protected:
            stats["skipped_recreated"] += 1
            continue
        if api.delete_cache(cache["id"]):
            stats["deleted"] += 1
            stats["deleted_bytes"] += cache_size(cache)
    return stats


if __name__ == "__main__":
    print(json.dumps(cleanup(GitHubAPI())))
