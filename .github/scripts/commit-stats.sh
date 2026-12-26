#!/usr/bin/env bash
# Commit the generated stats cards through the GitHub API. GitHub signs the
# commit. Run this script from the root of the profile repository checkout.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
COMMIT_MESSAGE="Update stats cards"

main() {
  local work_dir path
  git add README.md generated
  if git diff --cached --quiet; then
    echo "no stats card changes to commit"
    return
  fi
  git diff --cached --stat

  work_dir=$(mktemp -d)
  : >"$work_dir/additions.jsonl"
  : >"$work_dir/deletions.jsonl"

  # jq reads file contents from a file because they exceed the size limit for
  # one command argument.
  while IFS= read -r -d '' path; do
    base64 <"$path" | tr -d '\n' >"$work_dir/contents"
    jq -n --arg path "$path" --rawfile contents "$work_dir/contents" \
      '{path: $path, contents: $contents}' >>"$work_dir/additions.jsonl"
  done < <(git diff --cached --name-only --no-renames --diff-filter=d -z)

  while IFS= read -r -d '' path; do
    jq -n --arg path "$path" '{path: $path}' >>"$work_dir/deletions.jsonl"
  done < <(git diff --cached --name-only --no-renames --diff-filter=D -z)

  jq -n \
    --rawfile query "$SCRIPT_DIR/create-commit.graphql" \
    --arg repository "$GITHUB_REPOSITORY" \
    --arg branch "$TARGET_BRANCH" \
    --arg head "$(git rev-parse HEAD)" \
    --arg message "$COMMIT_MESSAGE" \
    --slurpfile additions "$work_dir/additions.jsonl" \
    --slurpfile deletions "$work_dir/deletions.jsonl" \
    '{
      query: $query,
      variables: {
        input: {
          branch: {repositoryNameWithOwner: $repository, branchName: $branch},
          expectedHeadOid: $head,
          message: {headline: $message},
          fileChanges: {additions: $additions, deletions: $deletions}
        }
      }
    }' >"$work_dir/request.json"

  gh api graphql --input "$work_dir/request.json" \
    --jq '.data.createCommitOnBranch.commit | "Created commit \(.oid) verified=\(.signature.isValid)"'
}

main
