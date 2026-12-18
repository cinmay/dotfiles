#!/usr/bin/env bash
#
# Keeps a read-only local copy of every repository in the Tidsbanken GitHub
# organization, for agents to search and read. See SKILL.md.
#
# Everything in the mirror folder belongs to this script, so a run on an empty
# machine builds the whole mirror. A run:
#   1. Lists the organization's repositories with gh.
#   2. Moves clones of repositories that were archived to _Archived/, and back
#      to repos/ when they are taken out of the archive.
#   3. Removes clones of repositories that were deleted or renamed.
#   4. Clones what is missing, and resets every active clone to the latest
#      remote state. Archived clones are fetched only when they are first
#      cloned or moved: GitHub makes archived repositories read-only.
#   5. Writes INDEX.md, README.md and CLAUDE.md.
#
# Local changes inside the mirror are discarded on every run. Nobody develops here.
#
# Settings (environment variables):
#   MIRROR=~/tidsbanken-mirror  where the mirror lives
#   ORG=Tidsbanken              organization to mirror
#   JOBS=8                      repositories synced in parallel
#   BRANCH=sandkasse            branch to check out when it exists, else the default branch
#   FORCE=1                     allow removing more than MAX_REMOVE_PERCENT of the clones
#   MAX_REMOVE_PERCENT=20       safety limit for removals in one run
#   REPO_LIST=<file>            read the repository list from this JSON file instead of GitHub (for tests)

set -euo pipefail
shopt -s nullglob

MIRROR="${MIRROR:-$HOME/tidsbanken-mirror}"
ORG="${ORG:-Tidsbanken}"
JOBS="${JOBS:-8}"
BRANCH="${BRANCH:-sandkasse}"
FORCE="${FORCE:-0}"
MAX_REMOVE_PERCENT="${MAX_REMOVE_PERCENT:-20}"

ACTIVE_DIR="$MIRROR/repos"
ARCHIVED_DIR="$MIRROR/_Archived"
LIST_FILE="$MIRROR/.repos.json"
LOG_DIR="$MIRROR/.sync-log"
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
# A missing credential must fail that one repository instead of hanging the run on a prompt.
export GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}"

for tool in git gh jq xargs; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done

mkdir -p "$ACTIVE_DIR" "$ARCHIVED_DIR"
rm -rf "$LOG_DIR"
mkdir -p "$LOG_DIR"

log() { echo "$2" >> "$LOG_DIR/$1"; }
count() { [ -f "$LOG_DIR/$1" ] && wc -l < "$LOG_DIR/$1" | tr -d ' ' || echo 0; }

# 1. List repositories. Write to a temporary file first so a failed call
#    never leaves a half-written list behind.
list_repos() {
    if [ -n "${REPO_LIST:-}" ]; then
        cat "$REPO_LIST"
        return
    fi
    gh auth status >/dev/null 2>&1 || { echo "gh is not logged in. Run: gh auth login" >&2; return 1; }
    local attempt
    for attempt in 1 2 3 4; do
        if gh repo list "$ORG" --limit 2000 \
            --json name,isArchived,isEmpty,description,primaryLanguage,pushedAt,defaultBranchRef,sshUrl,url; then
            return
        fi
        [ "$attempt" -lt 4 ] || return 1
        echo "Listing failed (attempt $attempt), retrying in $((attempt * 15)) seconds..." >&2
        sleep $((attempt * 15))
    done
}

echo "Listing repositories in $ORG..."
list_repos > "$LIST_FILE.tmp" || { echo "Could not list repositories. Nothing was changed." >&2; exit 1; }
# Empty repositories have nothing to read and cannot be checked out, so they are left out everywhere.
active_names="$(jq -r '.[] | select((.isEmpty | not) and (.isArchived | not)) | .name' "$LIST_FILE.tmp")"
archived_names="$(jq -r '.[] | select((.isEmpty | not) and .isArchived) | .name' "$LIST_FILE.tmp")"
if [ -z "$active_names$archived_names" ]; then
    echo "GitHub returned no repositories. Stopping before changing anything." >&2
    exit 1
fi
mv "$LIST_FILE.tmp" "$LIST_FILE"

# Use the same protocol as gh does for cloning (ssh or https).
protocol="$(gh config get git_protocol -h github.com 2>/dev/null || true)"
[ -n "$protocol" ] || protocol="$(gh config get git_protocol 2>/dev/null || echo https)"
[ "$protocol" = "ssh" ] && url_field="sshUrl" || url_field="url"

# Only folders that are clones from this organization are ever moved or removed.
is_org_clone() {
    local origin
    origin="$(git -C "$1" remote get-url origin 2>/dev/null || true)"
    [[ "${origin,,}" == *"${ORG,,}/"* ]]
}
listed() { grep -qxF "$2" <<<"$1"; }

# 2 and 3. Move clones whose archive state changed, and collect clones of
#    repositories that are gone. Moved clones are synced in step 4.
to_remove=()
for dir in "$ACTIVE_DIR"/*/ "$ARCHIVED_DIR"/*/; do
    dir="${dir%/}"
    name="$(basename "$dir")"
    if ! is_org_clone "$dir"; then
        echo "Skipping $dir: not a clone from $ORG, left untouched." >&2
        continue
    fi
    if [ "$(dirname "$dir")" = "$ACTIVE_DIR" ]; then
        listed "$active_names" "$name" && continue
        listed "$archived_names" "$name" && { target="$ARCHIVED_DIR/$name"; status=archived; }
    else
        listed "$archived_names" "$name" && continue
        listed "$active_names" "$name" && { target="$ACTIVE_DIR/$name"; status=restored; }
    fi
    if ! listed "$active_names" "$name" && ! listed "$archived_names" "$name"; then
        to_remove+=("$dir")
    elif [ -e "$target" ]; then
        echo "Not moving $dir: $target is in the way." >&2
    else
        mv "$dir" "$target"
        log moved "$name"
        printf '%-9s %s\n' "$status" "$name"
    fi
done

local_count=$(( $(find "$ACTIVE_DIR" "$ARCHIVED_DIR" -mindepth 1 -maxdepth 1 -type d | wc -l) ))
if [ "${#to_remove[@]}" -gt 0 ] && [ "$FORCE" != "1" ]; then
    percent=$(( ${#to_remove[@]} * 100 / local_count ))
    if [ "$percent" -gt "$MAX_REMOVE_PERCENT" ]; then
        echo "Would remove ${#to_remove[@]} of $local_count clones ($percent%), above the" >&2
        echo "$MAX_REMOVE_PERCENT% safety limit. Check the list below, then rerun with FORCE=1." >&2
        printf '  %s\n' "${to_remove[@]}" >&2
        exit 1
    fi
fi
for dir in "${to_remove[@]}"; do
    printf '%-9s %s\n' removed "$(basename "$dir") (deleted or renamed on GitHub)"
    rm -rf "${dir:?}"
    log removed "$(basename "$dir")"
done

# 4. Clone or update. Each repository runs in its own process; a failure is
#    logged and does not stop the others.
sync_one() {
    local name url default_branch dir branch
    IFS=$'\t' read -r name url default_branch dir <<<"$1"

    if [ ! -d "$dir/.git" ]; then
        rm -rf "$dir"
        if ! git clone --quiet --no-checkout "$url" "$dir" 2>"$LOG_DIR/$name.err"; then
            log failed "$name"; return 0
        fi
        log cloned "$name"
    else
        git -C "$dir" remote set-url origin "$url"
        if ! git -C "$dir" fetch --quiet --prune origin 2>"$LOG_DIR/$name.err"; then
            log failed "$name"; return 0
        fi
        log updated "$name"
    fi

    # Pushing from the mirror is never intended. Make it fail.
    git -C "$dir" remote set-url --push origin "DISABLED-read-only-mirror"

    if git -C "$dir" show-ref --verify --quiet "refs/remotes/origin/$BRANCH"; then
        branch="$BRANCH"
    else
        branch="$default_branch"
    fi
    if ! { git -C "$dir" checkout --quiet --force -B "$branch" "origin/$branch" \
            && git -C "$dir" reset --quiet --hard "origin/$branch" \
            && git -C "$dir" clean --quiet -fdx; } 2>>"$LOG_DIR/$name.err"; then
        log failed "$name"; return 0
    fi
    rm -f "$LOG_DIR/$name.err"
}
export -f sync_one log
export LOG_DIR BRANCH

# Active repositories are always synced. Archived ones only when missing or
# just moved, since they no longer change.
moved="$(cat "$LOG_DIR/moved" 2>/dev/null || true)"
work="$(jq -r --arg f "$url_field" --arg active "$ACTIVE_DIR" --arg archived "$ARCHIVED_DIR" \
    '.[] | select(.isEmpty | not)
     | [.name, .[$f], (.defaultBranchRef.name // "master"), (if .isArchived then $archived else $active end) + "/" + .name]
     | @tsv' "$LIST_FILE" \
    | while IFS=$'\t' read -r name url default_branch dir; do
        if [ "$dir" = "$ARCHIVED_DIR/$name" ] && [ -d "$dir/.git" ] && ! listed "$moved" "$name"; then
            continue
        fi
        printf '%s\t%s\t%s\t%s\n' "$name" "$url" "$default_branch" "$dir"
    done)"

if [ -n "$work" ]; then
    echo "Syncing $(wc -l <<<"$work" | tr -d ' ') repositories ($JOBS at a time)..."
    xargs -d '\n' -P "$JOBS" -I{} bash -c 'sync_one "$1"' _ {} <<<"$work"
fi

# 5. Write INDEX.md, README.md and CLAUDE.md.
index_rows() {
    local archived="$1" folder="$2"
    jq -r --argjson archived "$archived" \
        '.[] | select((.isEmpty | not) and .isArchived == $archived)
         | [.name, (.primaryLanguage.name // ""), (.pushedAt[0:10]), ((.description // "") | gsub("[\r\n]+"; " "))]
         | join("\u001f")' "$LIST_FILE" \
        | sort -f \
        | while IFS=$'\x1f' read -r name language pushed description; do
            checked_out="$(git -C "$folder/$name" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "not synced")"
            echo "| \`$name\` | \`$checked_out\` | $language | $pushed | ${description//|/\\|} |"
        done
}

now="$(date '+%Y-%m-%d %H:%M %Z')"
active_count=$(grep -c . <<<"$active_names" || true)
archived_count=$(grep -c . <<<"$archived_names" || true)
header="| Repository | Checked out | Language | Last push | Description |
|---|---|---|---|---|"
cat > "$MIRROR/INDEX.md.tmp" <<EOF
# Repository index

Generated by \`sync.sh\` on **$now**. Do not edit; the next run overwrites it.

Checked out: \`$BRANCH\` when it exists, otherwise the default branch.

## Active

$active_count repositories in \`repos/\`: the code as it is today.

$header
$(index_rows false "$ACTIVE_DIR")

## Archived

$archived_count repositories in \`_Archived/\`: no longer maintained or deployed. Read them for history only.

$header
$(index_rows true "$ARCHIVED_DIR")
EOF
mv "$MIRROR/INDEX.md.tmp" "$MIRROR/INDEX.md"

cat > "$MIRROR/README.md" <<EOF
# Tidsbanken code mirror (read-only)

Generated by \`$SCRIPT\`. Do not edit; the next run overwrites it. The \`tidsbanken-mirror\` skill
explains the mirror and the script.

A local copy of every repository in the \`$ORG\` GitHub organization, for agents to search and
read code across repositories. Nobody develops here.

- \`repos/<name>/\`: every active repository. This is the code as it is today.
- \`_Archived/<name>/\`: every archived repository. It is no longer maintained or deployed. Search
  it only for history or how something used to be solved, and never present it as how the system
  works now.
- \`INDEX.md\`: every repository with branch, language, last push and description, active and
  archived in separate sections, and the time of the last sync. Start there, or with
  \`tb-home/repos/\`, which says what each repository is for.

## Rules

1. **Read only.** Do not edit, commit, push, build, run tests or run scripts here. Every sync
   discards local changes, and pushing is disabled in every clone.
2. **Change code in the developer's own clone**, usually \`~/repos/<name>\`, which may be on another
   branch. Check what you found here against it before relying on it.
3. **Check freshness** in \`INDEX.md\`. If the sync is more than a day old and current code matters,
   run \`$SCRIPT\` or say that the code may be out of date.

## Searching

\`\`\`sh
rg --type cs 'ContextFactory.Create<' repos/            # active code only
rg --type cs 'ContextFactory.Create<' repos/ _Archived/  # including archived code
git -C repos/api-folk show origin/master:Tidsbanken.Api.Folk/Program.cs  # another branch
grep -i 'payroll' INDEX.md                              # find a repository
\`\`\`

Clones are full clones with every remote branch, so \`git log -S\` and \`git blame\` work offline.
EOF
echo "@README.md" > "$MIRROR/CLAUDE.md"

echo
echo "Done: $(count cloned) cloned, $(count updated) updated, $(count moved) moved, $(count removed) removed, $(count failed) failed."
if [ -f "$LOG_DIR/failed" ]; then
    echo "Failed (details in $LOG_DIR/<name>.err):"
    sed 's/^/  /' "$LOG_DIR/failed"
    exit 1
fi
