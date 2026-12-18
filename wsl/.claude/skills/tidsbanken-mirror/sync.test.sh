#!/usr/bin/env bash
#
# Behavior tests for sync.sh. They run against local bare repositories in a
# temporary folder, so they need no network and no GitHub login.
#
#   ./sync.test.sh

set -uo pipefail

SYNC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sync.sh"
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
failures=0

# --- Helpers -------------------------------------------------------------

# A fresh mirror folder with an empty repository list for each test.
setup() {
    TEST_DIR="$(mktemp -d)"
    export MIRROR="$TEST_DIR/mirror" REPO_LIST="$TEST_DIR/repos.json" JOBS=2
    export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig"
    unset FORCE MAX_REMOVE_PERCENT
    git config --global init.defaultBranch master
    git config --global advice.detachedHead false
    echo '[]' > "$REPO_LIST"
}

# Creates a repository "on GitHub" (a bare repository in a folder named after
# the organization, as its URL would be) with one commit on master, and lists it.
github_repo() {
    local name="$1" archived="${2:-false}" seed="$TEST_DIR/seed-$1"
    git init --quiet "$seed"
    echo "first" > "$seed/README.md"
    git -C "$seed" add README.md && git -C "$seed" commit --quiet -m "First"
    git clone --quiet --bare "$seed" "$TEST_DIR/Tidsbanken/$name.git"
    jq --arg name "$name" --arg url "$TEST_DIR/Tidsbanken/$name.git" --argjson archived "$archived" \
        '. + [{name: $name, sshUrl: $url, url: $url, isArchived: $archived, isEmpty: false,
               description: "About \($name)", primaryLanguage: null, pushedAt: "2026-01-01T00:00:00Z",
               defaultBranchRef: {name: "master"}}]' \
        "$REPO_LIST" > "$REPO_LIST.tmp" && mv "$REPO_LIST.tmp" "$REPO_LIST"
}

# Pushes a commit to a branch of the repository on GitHub, as a developer would.
push_to_github() {
    local name="$1" branch="$2" text="$3" other="$TEST_DIR/elsewhere-$1"
    [ -d "$other" ] || git clone --quiet "$TEST_DIR/Tidsbanken/$name.git" "$other"
    git -C "$other" fetch --quiet
    git -C "$other" checkout --quiet -B "$branch" "origin/$branch" 2>/dev/null \
        || git -C "$other" checkout --quiet -B "$branch" origin/master
    echo "$text" > "$other/README.md"
    git -C "$other" commit --quiet -am "Change on $branch"
    git -C "$other" push --quiet origin "$branch"
}

set_archived() {
    jq --arg name "$1" --argjson archived "$2" \
        'map(if .name == $name then .isArchived = $archived else . end)' \
        "$REPO_LIST" > "$REPO_LIST.tmp" && mv "$REPO_LIST.tmp" "$REPO_LIST"
}

delete_from_github() {
    jq --arg name "$1" 'map(select(.name != $name))' "$REPO_LIST" > "$REPO_LIST.tmp" \
        && mv "$REPO_LIST.tmp" "$REPO_LIST"
}

run_sync() {
    OUTPUT="$("$SYNC" 2>&1)" && EXIT_CODE=0 || EXIT_CODE=$?
}

assert_equal() {
    if [ "$1" != "$2" ]; then
        echo "    expected: $1"
        echo "    actual:   $2"
        return 1
    fi
}

assert_exists() {
    [ -e "$1" ] || { echo "    missing: $1"; return 1; }
}

assert_missing() {
    [ ! -e "$1" ] || { echo "    should not exist: $1"; return 1; }
}

assert_output_has() {
    grep -qE "$1" <<<"$OUTPUT" || { echo "    output lacks /$1/:"; sed 's/^/      /' <<<"$OUTPUT"; return 1; }
}

test_case() {
    local name="$1"
    setup
    # Not inside the if: bash ignores set -e in a condition, and every assertion must stop the test.
    ( set -e; "$name" )
    if [ $? -eq 0 ]; then
        echo "ok    $name"
    else
        echo "FAIL  $name"
        failures=$((failures + 1))
    fi
    rm -rf "$TEST_DIR"
}

# --- Tests ---------------------------------------------------------------

# Given an empty machine and an organization with active and archived repositories.
# When the mirror is synced.
# Then the whole mirror is built: active and archived clones, the index and the instructions.
first_run_builds_the_whole_mirror() {
    # Given
    local expected_files=(repos/api INDEX.md README.md CLAUDE.md _Archived/old-api)
    github_repo api
    github_repo old-api true

    # When
    run_sync

    # Then
    assert_equal 0 "$EXIT_CODE"
    for file in "${expected_files[@]}"; do assert_exists "$MIRROR/$file"; done
    assert_missing "$MIRROR/repos/old-api"
    assert_missing "$MIRROR/_Archived/api"
}

# Given an active repository with a sandkasse branch.
# When the mirror is synced.
# Then sandkasse is checked out, because that is where new work lands.
active_repository_is_on_sandkasse() {
    # Given
    local expected="newest"
    github_repo api
    push_to_github api sandkasse "$expected"

    # When
    run_sync

    # Then
    assert_equal sandkasse "$(git -C "$MIRROR/repos/api" branch --show-current)"
    assert_equal "$expected" "$(cat "$MIRROR/repos/api/README.md")"
}

# Given an active repository without a sandkasse branch.
# When the mirror is synced.
# Then its default branch is checked out.
repository_without_sandkasse_is_on_default_branch() {
    # Given
    local expected=master
    github_repo api

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(git -C "$MIRROR/repos/api" branch --show-current)"
}

# Given a mirrored repository with local edits and stray files, and a new commit on GitHub.
# When the mirror is synced.
# Then the clone matches GitHub exactly: the edits and stray files are gone.
local_changes_are_discarded() {
    # Given
    local expected="from github"
    github_repo api
    run_sync
    echo "local edit" > "$MIRROR/repos/api/README.md"
    touch "$MIRROR/repos/api/stray.txt"
    push_to_github api master "$expected"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(cat "$MIRROR/repos/api/README.md")"
    assert_missing "$MIRROR/repos/api/stray.txt"
}

# Given a mirrored repository.
# When someone tries to push from the mirror.
# Then the push fails, because nobody develops in the mirror.
pushing_from_the_mirror_fails() {
    # Given
    local expected_exit=1
    github_repo api
    run_sync

    # When
    git -C "$MIRROR/repos/api" push --quiet origin master 2>/dev/null && actual_exit=0 || actual_exit=1

    # Then
    assert_equal "$expected_exit" "$actual_exit"
}

# Given a mirrored repository that gets one last commit and is then archived on GitHub.
# When the mirror is synced.
# Then it is moved to _Archived with that last commit, not deleted.
archived_repository_moves_to_archived() {
    # Given
    local expected="last words"
    github_repo api
    run_sync
    push_to_github api master "$expected"
    set_archived api true

    # When
    run_sync

    # Then
    assert_equal 0 "$EXIT_CODE"
    assert_missing "$MIRROR/repos/api"
    assert_equal "$expected" "$(cat "$MIRROR/_Archived/api/README.md")"
    assert_output_has '^archived +api'
}

# Given a repository in _Archived that is taken out of the archive on GitHub.
# When the mirror is synced.
# Then it moves back to repos.
unarchived_repository_moves_back() {
    # Given
    github_repo api true
    run_sync
    set_archived api false

    # When
    run_sync

    # Then
    assert_exists "$MIRROR/repos/api/README.md"
    assert_missing "$MIRROR/_Archived/api"
    assert_output_has '^restored +api'
}

# Given a mirrored repository, active or archived, that is deleted or renamed on GitHub.
# When the mirror is synced.
# Then its copy is removed; a renamed repository arrives under its new name.
deleted_repository_is_removed() {
    # Given
    export MAX_REMOVE_PERCENT=100
    github_repo api
    github_repo old-api true
    github_repo keep
    run_sync
    delete_from_github api
    delete_from_github old-api

    # When
    run_sync

    # Then
    assert_equal 0 "$EXIT_CODE"
    assert_missing "$MIRROR/repos/api"
    assert_missing "$MIRROR/_Archived/old-api"
    assert_exists "$MIRROR/repos/keep"
}

# Given more mirrored repositories gone from GitHub than the safety limit allows.
# When the mirror is synced.
# Then nothing is removed and the run fails, so a bad listing cannot wipe the mirror.
removals_above_the_safety_limit_stop_the_run() {
    # Given
    local expected_exit=1
    github_repo api
    github_repo keep
    run_sync
    delete_from_github api

    # When
    run_sync

    # Then
    assert_equal "$expected_exit" "$EXIT_CODE"
    assert_exists "$MIRROR/repos/api"
}

# Given a folder in repos that is not a clone from the organization.
# When the mirror is synced.
# Then it is left untouched.
foreign_folder_is_left_alone() {
    # Given
    github_repo api
    mkdir -p "$MIRROR/repos/notes"
    echo "mine" > "$MIRROR/repos/notes/todo.txt"

    # When
    run_sync

    # Then
    assert_equal mine "$(cat "$MIRROR/repos/notes/todo.txt")"
}

# Given GitHub returns no repositories, as it would for a broken login.
# When the mirror is synced.
# Then the run fails and the mirror is left as it was.
empty_listing_changes_nothing() {
    # Given
    local expected_exit=1
    github_repo api
    run_sync
    echo '[]' > "$REPO_LIST"

    # When
    run_sync

    # Then
    assert_equal "$expected_exit" "$EXIT_CODE"
    assert_exists "$MIRROR/repos/api"
}

# Given active and archived repositories.
# When the mirror is synced.
# Then the index lists them in separate sections, so an agent can tell current from old code.
index_separates_active_and_archived() {
    # Given
    github_repo api
    github_repo old-api true

    # When
    run_sync

    # Then
    local active archived
    active="$(sed -n '/^## Active/,/^## Archived/p' "$MIRROR/INDEX.md")"
    archived="$(sed -n '/^## Archived/,$p' "$MIRROR/INDEX.md")"
    grep -qF '`api`' <<<"$active" || { echo "    api is not under Active"; return 1; }
    grep -qF '`old-api`' <<<"$archived" || { echo "    old-api is not under Archived"; return 1; }
    ! grep -qF '`old-api`' <<<"$active" || { echo "    old-api is under Active"; return 1; }
}

# --- Run -----------------------------------------------------------------

for test in $(declare -F | awk '{print $3}' | grep -vE '^(setup|github_repo|push_to_github|set_archived|delete_from_github|run_sync|assert_.*|test_case)$'); do
    test_case "$test"
done

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures failed"
    exit 1
fi
echo "All passed"
