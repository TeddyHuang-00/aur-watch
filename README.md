# Watches the AUR updater repos and files an issue here when a run fails or
# a schedule goes quiet.

Watched repos (all keep an AUR package in step with upstream releases; they
are public, so standard GitHub-hosted runners there are free and unmetered):

| Repo | Package(s) | Schedule (UTC) | Max gap |
|---|---|---|---|
| rex-aur | rex-bin, rex-preview-bin, rex-snapshot-bin | daily 06:17 | 26h |
| koharu-aur | koharu-bin | 2×/day 06:41/18:41 | 14h |
| jjui-aur | jjui-bin | daily 05:23 | 26h |
| freetoken-desktop-aur | freetoken-desktop-bin | daily 04:37 | 26h |

`scripts/watch.sh` runs every 2 hours (`.github/workflows/watch.yml`). For
each repo it checks the latest workflow run:

- **failure** (or timed_out / action_required) → opens or updates an issue
  labeled `failure`, with the run link and the failing step. The same run is
  not re-reported.
- **success** → closes that repo's open issues ("all clear").
- **gap** larger than the max above between consecutive runs → an issue
  labeled `stalled` (the schedule stopped firing, or runs are being skipped).

One open issue per repo per label; state lives in the issues, nothing else is
stored. Issues here notify by email and the mobile app like any GitHub
issue — watch this repo to receive them.

To test locally: `scripts/watch.sh` (needs `gh` authenticated).
