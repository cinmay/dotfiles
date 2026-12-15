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

# A fresh home folder with an empty repository list for each test.
setup() {
    TEST_DIR="$(mktemp -d)"
    export HOME="$TEST_DIR/home" WORKSPACE="$TEST_DIR/home/personal" REPO_LIST="$TEST_DIR/repos.json"
    export GIT_CONFIG_GLOBAL="$TEST_DIR/gitconfig"
    # Not the real dotfiles this script lives in; tests that need one clone it here.
    export DOTFILES="$TEST_DIR/no-dotfiles"
    git config --global init.defaultBranch main
    git config --global advice.detachedHead false
    mkdir -p "$HOME"
    echo '[]' > "$REPO_LIST"
}

# Creates a repository "on GitHub" (a bare repository) with one commit, and lists it.
github_repo() {
    local name="$1" archived="${2:-false}" seed="$TEST_DIR/seed-$1"
    git init --quiet "$seed"
    echo "first" > "$seed/README.md"
    git -C "$seed" add README.md && git -C "$seed" commit --quiet -m "First"
    git clone --quiet --bare "$seed" "$TEST_DIR/github/$name.git"
    jq --arg name "$name" --arg url "$TEST_DIR/github/$name.git" --argjson archived "$archived" \
        '. + [{name: $name, owner: {login: "cinmay"}, sshUrl: $url, url: "https://github.com/cinmay/\($name)",
               isArchived: $archived, isEmpty: false, description: "About \($name)",
               primaryLanguage: null, defaultBranchRef: {name: "main"}}]' \
        "$REPO_LIST" > "$REPO_LIST.tmp" && mv "$REPO_LIST.tmp" "$REPO_LIST"
}

# Pushes a commit to the repository on GitHub, as an agent on another machine would.
push_from_elsewhere() {
    local name="$1" file="$2" text="$3" other="$TEST_DIR/elsewhere-$1"
    [ -d "$other" ] || git clone --quiet "$TEST_DIR/github/$name.git" "$other"
    git -C "$other" pull --quiet
    echo "$text" > "$other/$file"
    git -C "$other" add "$file" && git -C "$other" commit --quiet -m "Change $file elsewhere"
    git -C "$other" push --quiet
}

commit_locally() {
    local name="$1" file="$2" text="$3"
    echo "$text" > "$WORKSPACE/$name/$file"
    git -C "$WORKSPACE/$name" add "$file" && git -C "$WORKSPACE/$name" commit --quiet -m "Change $file here"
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

# Given a repository on GitHub that the workspace does not have.
# When the workspace is synced.
# Then it is cloned, and commits in it use the personal identity.
missing_repository_is_cloned_with_personal_identity() {
    # Given
    local expected_email="633842+cinmay@users.noreply.github.com"
    github_repo notes

    # When
    run_sync

    # Then
    assert_equal "first" "$(cat "$WORKSPACE/notes/README.md")"
    assert_equal "$expected_email" "$(git -C "$WORKSPACE/notes" config user.email)"
    assert_output_has '^cloned +notes'
}

# Given an archived repository on GitHub.
# When the workspace is synced.
# Then it is not cloned.
archived_repository_is_not_cloned() {
    # Given
    local expected_missing="$WORKSPACE/old"
    github_repo notes
    github_repo old true

    # When
    run_sync

    # Then
    [ ! -e "$expected_missing" ] || { echo "    $expected_missing exists"; return 1; }
}

# Given a clean clone and a commit pushed from another machine.
# When the workspace is synced.
# Then the clone has the new commit.
clean_clone_gets_new_commits() {
    # Given
    local expected="from elsewhere"
    github_repo notes
    run_sync
    push_from_elsewhere notes README.md "$expected"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(cat "$WORKSPACE/notes/README.md")"
    assert_output_has '^updated +notes'
}

# Given a clone where an agent has uncommitted changes.
# When the workspace is synced.
# Then the changes are left exactly as they were.
uncommitted_work_is_left_alone() {
    # Given
    local expected="work in progress"
    github_repo notes
    run_sync
    echo "$expected" > "$WORKSPACE/notes/README.md"
    push_from_elsewhere notes other.md "elsewhere"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(cat "$WORKSPACE/notes/README.md")"
    assert_output_has '^skipped +notes: uncommitted changes'
}

# Given an unpushed local commit and a different file changed on GitHub.
# When the workspace is synced.
# Then the local commit is rebased on top of GitHub's commit.
unpushed_commit_is_rebased_onto_new_commits() {
    # Given
    local expected_log=$'Change local.md here\nChange other.md elsewhere\nFirst'
    github_repo notes
    run_sync
    commit_locally notes local.md "here"
    push_from_elsewhere notes other.md "elsewhere"

    # When
    run_sync

    # Then
    assert_equal "$expected_log" "$(git -C "$WORKSPACE/notes" log --format=%s)"
}

# Given an unpushed local commit that conflicts with a commit on GitHub.
# When the workspace is synced.
# Then the conflict is reported, the clone is left as it was, and the run fails.
conflicting_commit_is_reported_and_left_as_it_was() {
    # Given
    local expected_head
    github_repo notes
    run_sync
    commit_locally notes README.md "here"
    expected_head="$(git -C "$WORKSPACE/notes" rev-parse HEAD)"
    push_from_elsewhere notes README.md "elsewhere"

    # When
    run_sync

    # Then
    assert_equal "$expected_head" "$(git -C "$WORKSPACE/notes" rev-parse HEAD)"
    assert_equal "" "$(git -C "$WORKSPACE/notes" status --porcelain)"
    assert_output_has '^conflict +notes'
    assert_equal 1 "$EXIT_CODE"
}

# Given the dotfiles clone that stow uses, outside the home folder's top level.
# When the workspace is synced.
# Then the workspace links to that clone instead of cloning it again.
dotfiles_clone_in_use_is_linked() {
    # Given
    local expected="$HOME/Documents/dotfiles"
    github_repo dotfiles
    git clone --quiet "$TEST_DIR/github/dotfiles.git" "$expected"
    export DOTFILES="$expected"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(readlink "$WORKSPACE/dotfiles")"
    assert_output_has '^linked +dotfiles'
}

# Given the user's own clone of a repository in their home folder.
# When the workspace is synced.
# Then the workspace gets a clone of its own, so agents never work in the user's clone.
users_own_clone_is_not_linked() {
    # Given
    local expected_clone="$WORKSPACE/notes"
    github_repo notes
    git clone --quiet "$TEST_DIR/github/notes.git" "$HOME/notes"

    # When
    run_sync

    # Then
    [ ! -L "$expected_clone" ] || { echo "    $expected_clone is a link"; return 1; }
    [ -d "$expected_clone/.git" ] || { echo "    $expected_clone is not a clone"; return 1; }
}

# Given a link in the workspace to the user's own clone elsewhere.
# When the workspace is synced.
# Then it is reported, and the user's clone is not updated.
link_to_users_own_clone_is_blocked() {
    # Given
    local expected_head
    github_repo notes
    git clone --quiet "$TEST_DIR/github/notes.git" "$HOME/Documents/notes"
    expected_head="$(git -C "$HOME/Documents/notes" rev-parse HEAD)"
    mkdir -p "$WORKSPACE"
    ln -s "$HOME/Documents/notes" "$WORKSPACE/notes"
    push_from_elsewhere notes other.md "elsewhere"

    # When
    run_sync

    # Then
    assert_equal "$expected_head" "$(git -C "$HOME/Documents/notes" rev-parse HEAD)"
    assert_output_has '^blocked +notes'
}

# Given a folder in the workspace with a repository's name that is not its clone.
# When the workspace is synced.
# Then the folder is reported and left untouched.
folder_that_is_not_the_clone_is_blocked() {
    # Given
    local expected="my own file"
    github_repo notes
    mkdir -p "$WORKSPACE/notes"
    echo "$expected" > "$WORKSPACE/notes/file.txt"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(cat "$WORKSPACE/notes/file.txt")"
    assert_output_has '^blocked +notes'
}

# Given a clone of a repository that is no longer active on GitHub.
# When the workspace is synced.
# Then it is reported as an orphan and kept.
repository_gone_from_github_is_reported_and_kept() {
    # Given
    local expected_dir="$WORKSPACE/notes"
    github_repo notes
    run_sync
    jq 'map(.isArchived = true)' "$REPO_LIST" > "$REPO_LIST.tmp" && mv "$REPO_LIST.tmp" "$REPO_LIST"
    github_repo other

    # When
    run_sync

    # Then
    [ -d "$expected_dir/.git" ] || { echo "    $expected_dir was removed"; return 1; }
    assert_output_has '^orphan +notes'
}

# Given repositories on GitHub.
# When the workspace is synced.
# Then the repo map lists them, and the last sync time is recorded.
repo_map_lists_every_repository() {
    # Given
    local expected_rows=$'| `alpha` | cinmay |  | About alpha |\n| `beta` | cinmay |  | About beta |'
    github_repo beta
    github_repo alpha

    # When
    run_sync

    # Then
    assert_equal "$expected_rows" "$(grep '^| `' "$WORKSPACE/AGENTS.md")"
    assert_equal "@AGENTS.md" "$(tail -1 "$WORKSPACE/CLAUDE.md")"
    [ -s "$WORKSPACE/_local/last-sync" ] || { echo "    no last-sync"; return 1; }
}

# Given an AGENTS.md in the workspace that someone else wrote.
# When the workspace is synced.
# Then it is kept as it is.
hand_written_repo_map_is_kept() {
    # Given
    local expected="# My own notes"
    github_repo notes
    mkdir -p "$WORKSPACE"
    echo "$expected" > "$WORKSPACE/AGENTS.md"

    # When
    run_sync

    # Then
    assert_equal "$expected" "$(cat "$WORKSPACE/AGENTS.md")"
    assert_output_has '^kept +AGENTS.md'
}

for test in $(declare -F | awk '{print $3}' | grep -vE '^(setup|github_repo|push_from_elsewhere|commit_locally|run_sync|assert_.*|test_case)$'); do
    test_case "$test"
done

echo
[ "$failures" -eq 0 ] && echo "All tests passed." || { echo "$failures failed."; exit 1; }
