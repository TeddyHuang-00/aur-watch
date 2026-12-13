#!/usr/bin/env bash
# Watches the AUR updater repos and files an issue on aur-watch when a run
# fails or a schedule goes quiet.
#
#   scripts/watch.sh
#
# For every repo:workflow:maxgap entry it looks at the most recent workflow
# run:
#   - a failure newer than the run recorded in the open issue -> the issue is
#     updated (or a new one opened) with the run link and failing step;
#   - a success closes any open failure/stall issue (all clear);
#   - a gap larger than the repo's maxgap between consecutive runs -> a
#     "schedule stalled" issue.
#
# One open issue per repo per label (failure, stalled): the run id is
# recorded in the body so the same failure is not re-reported.
#
# The AUR repos are public, so their Actions history is world-readable; the
# watcher itself stays private and never echoes run details beyond what the
# public runs already show.
#
# Needs gh (authenticated; GH_TOKEN in Actions) and jq.
set -euo pipefail

# repo:max-hours-between-runs. The watcher runs once a day, so a gap can be
# at most ~24h plus GitHub's schedule jitter before the check itself notices;
# the margins below are one schedule period plus slack.
REPOS=(
	"rex-aur:30"
	"koharu-aur:18"
	"jjui-aur:30"
	"freetoken-desktop-aur:30"
)
OWNER=TeddyHuang-00
REPO="$OWNER/aur-watch"
WF=".github/workflows/update.yml"

# epoch of an ISO-8601 timestamp, portable across GNU and BSD date.
epoch() { date -d "$1" +%s 2>/dev/null || date -j -f "%Y-%m-%dT%H:%M:%SZ" "$1" +%s; }

issue_for() { # $1=label -> "number body" of the open issue with that label, if any
	gh issue list -R "$REPO" --label "$1" --state open --limit 1 \
		--json number,body --jq 'if length == 0 then empty else .[0] | "\(.number)\n\(.body)" end' 2>/dev/null || true
}

report() { # $1=label $2=title $3=body
	local label=$1 title=$2 body=$3 num
	num=$(issue_for "$label" | head -n1)
	if [[ -z "$num" ]]; then
		gh issue create -R "$REPO" --title "$title" --label "$label" --body "$body" >/dev/null
		echo "opened: $title"
	else
		gh issue edit "$num" -R "$REPO" --title "$title" --body "$body" >/dev/null
		echo "updated #$num: $title"
	fi
}

clear_issues() { # $1=repo: close open issues whose title names this repo
	local num
	while read -r num; do
		[[ -n "$num" ]] || continue
		gh issue comment "$num" -R "$REPO" --body "$OWNER/$1: latest run succeeded, all clear." >/dev/null
		gh issue close "$num" -R "$REPO" >/dev/null
		echo "$1: closed issue #$num"
	done < <(gh issue list -R "$REPO" --state open --json number,title --jq ".[] | select(.title | startswith(\"$OWNER/$1:\")) | .number")
}

for entry in "${REPOS[@]}"; do
	repo=${entry%%:*} maxgap=${entry##*:}
	wfid=$(gh api "repos/$OWNER/$repo/actions/workflows?per_page=100" --jq '.workflows[] | select(.path == ".github/workflows/update.yml") | .id' | head -n1) || {
		echo "::error::$repo: workflow not found" >&2
		continue
	}
	runs=$(gh api "repos/$OWNER/$repo/actions/workflows/$wfid/runs?per_page=3")
	run=$(jq -r '.workflow_runs[0] // empty' <<<"$runs")
	if [[ -z "$run" ]]; then
		report stalled "$OWNER/$repo: no workflow run recorded" \
			"The updater workflow has never run. Check that Actions is enabled and the schedule is not disabled."
		continue
	fi
	rid=$(jq -r .id <<<"$run")
	status=$(jq -r .status <<<"$run")
	concl=$(jq -r '.conclusion // empty' <<<"$run")
	created=$(jq -r .created_at <<<"$run")
	url="https://github.com/$OWNER/$repo/actions/runs/$rid"

	# Stall check: gap to the previous run larger than maxgap hours.
	prev=$(jq -r '.workflow_runs[1].created_at // empty' <<<"$runs")
	if [[ -n "$prev" ]]; then
		gap=$(( ($(epoch "$created") - $(epoch "$prev")) / 3600 ))
		if (( gap > maxgap )); then
			report stalled "$OWNER/$repo: schedule stalled (${gap}h gap)" \
				"The last run of $repo started at $created, ${gap}h after the previous one (expected at most ${maxgap}h). The schedule may have been disabled or runs are being skipped.\n\nRun: $url"
			continue
		fi
	fi

	case "$status/$concl" in
	completed/failure | completed/timed_out | completed/action_required)
		step=$(gh api "repos/$OWNER/$repo/actions/runs/$rid/jobs" --jq \
			'[.jobs[] | .steps[]? | select(.conclusion == "failure") | .name] | first // "unknown step"' 2>/dev/null || echo "unknown step")
		if issue_for failure | grep -q "runs/$rid\b"; then
			echo "$repo: issue already tracks run $rid"
		else
			report failure "$OWNER/$repo: run failed ($concl)" \
				"The latest run of $repo finished as $concl.\n\nFailing step: $step\nRun: $url"
		fi
		;;
	completed/success)
		clear_issues "$repo"
		echo "$repo: latest run succeeded"
		;;
	*)
		echo "$repo: run $rid is $status"
		;;
	esac
done
