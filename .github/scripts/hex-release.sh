#!/usr/bin/env bash
# Publish one tagged version to Hex at most once, then create its GitHub release.
#
#   plan              Print "upload" only when no earlier run uploaded this version.
#   record LOG STATUS Save what `mix hex.publish` reported in the draft release.
#   complete          Verify the public package, docs and tag, then publish the release.
#   status [--json]   Report each release stage and the one safe next step. Read-only.
#
# A draft GitHub release for the tag records each upload attempt. Hex keeps a
# staged release private until approval, so the draft is the only record that
# an upload happened. A retry never uploads while the draft exists.
set -euo pipefail

: "${TAG_NAME:?}" "${GITHUB_REPOSITORY:?}"
[[ "$TAG_NAME" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || exit 2

version=${TAG_NAME#v}
repo="repos/$GITHUB_REPOSITORY"
hex_api=${HEX_API:-https://hex.pm/api}
summary=${GITHUB_STEP_SUMMARY:-/dev/null}
marker='<!-- plumbline-hex-release '

say() { echo "$*" >&2; echo "$*" >>"$summary"; }
fail() { echo "::error::$*" >&2; echo "**Stopped:** $*" >>"$summary"; exit 1; }

# Parse Hex's UTC timestamps with jq on macOS and Linux. A failed parse is
# neither an expired approval nor permission to upload another package.
expiry_state() {
  jq -ner --arg expires "$1" --argjson clock "${NOW:-null}" '
    ($expires | fromdateiso8601) as $epoch |
    select(($epoch | todateiso8601) == $expires) |
    if $epoch <= ($clock // now) then "expired" else "pending" end'
}

# Print the public release JSON, or nothing when Hex has no public version.
hex_release() {
  local body code
  body=$(mktemp)
  code=$(curl -sS -o "$body" -w '%{http_code}' "$hex_api/packages/plumbline/releases/$version")
  case "$code" in
    200) cat "$body" ;;
    404) ;;
    *) fail "Hex returned HTTP $code for plumbline $version." ;;
  esac
  rm -f "$body"
}

# Print the GitHub release for the tag, including a draft, or nothing. After an
# update, GitHub lists a draft for a missing tag as `untagged-<hash>`, so a
# draft also matches by its name.
github_release() {
  gh api "$repo/releases?per_page=100" --paginate |
    jq -sc --arg tag "$TAG_NAME" '
      add // [] | map(select(.tag_name == $tag)) + map(select(.draft and .name == $tag)) | .[0] // empty'
}

# Read one field of the recorded upload state in $state.
field() { [[ -z "${state:-}" ]] || jq -r --arg key "$1" '.[$key] // ""' <<<"$state"; }

package_checksum() {
  jq -er --arg key "$1" '.[$key] | strings |
    select(length == 64 and test("^[0-9a-fA-F]{64}$")) | ascii_downcase'
}

draft_matches() {
  jq -e --arg sha "$1" '.target_commitish == $sha and $sha != ""' <<<"$2" >/dev/null
}

state_of() { jq -r '.body // ""' <<<"$1" | sed -n "s/^$marker\(.*\) -->$/\1/p"; }

save_state() {
  local id=$1 state=$2
  gh api --method PATCH "$repo/releases/$id" -f body="$marker$state -->" >/dev/null
}

plan() {
  local release state
  if [[ -n "$(hex_release)" ]]; then
    say "Hex already lists plumbline $version. Skipping the upload."
    return
  fi

  release=$(github_release)
  if [[ -n "$release" ]]; then
    state=$(state_of "$release")
    [[ -n "$state" ]] || fail "A GitHub release for $TAG_NAME exists, but Hex has no public $version."
    say "An earlier run already uploaded $TAG_NAME ($(jq -r .state <<<"$state")). Not uploading again."
    return
  fi

  gh api --method POST "$repo/releases" -f tag_name="$TAG_NAME" -f target_commitish="$GITHUB_SHA" -f name="$TAG_NAME" \
    -F draft=true -f body="$marker{\"state\":\"uploading\"} -->" >/dev/null
  echo upload
}

record() {
  local log=$1 status=$2 release id url expires package docs state
  release=$(github_release)
  [[ -n "$release" ]] || fail "The draft release for $TAG_NAME is missing."
  id=$(jq -r .id <<<"$release")

  url=$(sed -n 's/^Package staged for approval at \([^ ]*\) (expires at \([^)]*\)).*/\1/p' "$log" | head -n 1)
  expires=$(sed -n 's/^Package staged for approval at [^ ]* (expires at \([^)]*\)).*/\1/p' "$log" | head -n 1)
  package=$(sed -n 's/^Package SHA-256: \([0-9a-f]\{64\}\)$/\1/p' "$log" | head -n 1)
  docs=$(sed -n 's/^Documentation SHA-256: \([0-9a-f]\{64\}\)$/\1/p' "$log" | head -n 1)

  if [[ "$status" == 0 ]] && grep -q '^Package published to ' "$log"; then
    state=$(jq -nc '{state: "published"}')
  elif [[ "$status" == 0 && -n "$url" && -n "$expires" && -n "$package" ]] &&
    grep -q '^Documentation staged for approval at ' "$log"; then
    state=$(jq -nc --arg url "$url" --arg expires "$expires" --arg package "$package" \
      --arg docs "$docs" '{state: "staged", url: $url, expires: $expires, package: $package, docs: $docs}')
  else
    state=$(jq -nc --arg status "$status" --arg url "$url" '{state: "failed", status: $status, url: $url}')
    save_state "$id" "$state"
    fail "mix hex.publish exited $status without a complete publication or staged release. Check Hex before any retry."
  fi

  save_state "$id" "$state"
}

# Wait briefly for HexDocs to serve a version that Hex just made public.
docs_ready() {
  local url=$1 attempt
  for attempt in $(seq 1 "${DOCS_ATTEMPTS:-10}"); do
    curl -sSfL -o /dev/null "$url" && return 0
    sleep "${DOCS_DELAY:-15}"
  done
  return 1
}

complete() {
  local public release state checksum local_checksum docs_url tag_sha id notes prerelease=false
  public=$(hex_release)
  release=$(github_release)
  state=""
  [[ -z "$release" ]] || state=$(state_of "$release")

  local upload package
  upload=$(field state)
  package=$(field package)
  if [[ "$upload" == staged ]]; then
    draft_matches "$GITHUB_SHA" "$release" || fail "The draft target does not match $GITHUB_SHA."
    package=$(package_checksum package <<<"$state") || fail "Invalid staged package checksum."
  fi

  if [[ -z "$public" ]]; then
    case "$upload" in
      staged)
        local url expires expiry
        url=$(field url)
        expires=$(field expires)
        expiry=$(expiry_state "$expires") || fail "Cannot read the staged release expiry. Check the upload record."
        if [[ "$expiry" == expired ]]; then
          fail "The staged release expired at $expires. Confirm on Hex that nothing is pending or public before deleting the draft for $TAG_NAME."
        fi
        {
          echo "### Hex approval needed for $TAG_NAME"
          echo
          echo "- Approve: $url"
          echo "- Expires: $expires"
          echo "- Package SHA-256: \`$package\`"
          echo "- Docs SHA-256: \`$(field docs)\`"
          echo
          echo "After approval, run the publish operation again. It verifies Hex and creates the GitHub release without uploading."
          echo "If you reject the release, delete the draft release for $TAG_NAME before publishing again."
        } >>"$summary"
        echo "::warning::Hex staged plumbline $version for approval until $expires: $url" >&2
        return 0
        ;;
      "") fail "Hex has no public plumbline $version and no upload is recorded." ;;
      *) fail "Hex has no public plumbline $version. The recorded upload is $state. Check Hex before you delete the draft release for $TAG_NAME." ;;
    esac
  fi

  tag_sha=$(gh api "$repo/git/ref/tags/$TAG_NAME" --jq .object.sha)
  [[ "$tag_sha" == "$GITHUB_SHA" ]] || fail "$TAG_NAME points to $tag_sha, not $GITHUB_SHA."

  checksum=$(package_checksum checksum <<<"$public") || fail "Invalid Hex checksum."
  local_checksum=$(mix hex.build 2>&1 | sed -n 's/^Package checksum: \([0-9a-f]\{64\}\)$/\1/p')
  [[ "$checksum" == "$local_checksum" ]] ||
    fail "Hex checksum $checksum differs from the tagged build $local_checksum."
  if [[ -n "$package" && "$package" != "$checksum" ]]; then
    fail "Hex checksum $checksum differs from the staged package $package."
  fi

  docs_url=$(jq -r '.docs_html_url // ""' <<<"$public")
  if [[ "$(jq -r .has_docs <<<"$public")" != true || -z "$docs_url" ]] || ! docs_ready "$docs_url"; then
    fail "HexDocs does not serve plumbline $version."
  fi

  [[ "$TAG_NAME" == *-* ]] && prerelease=true
  if [[ -n "$release" && "$(jq -r .draft <<<"$release")" == false ]]; then
    say "The GitHub release for $TAG_NAME already exists. Hex, docs and tag match."
    return 0
  fi

  notes=$(gh api --method POST "$repo/releases/generate-notes" -f tag_name="$TAG_NAME" --jq .body)
  if [[ -n "$release" ]]; then
    id=$(jq -r .id <<<"$release")
    gh api --method PATCH "$repo/releases/$id" -f tag_name="$TAG_NAME" -F draft=false -F prerelease=$prerelease \
      -f name="$TAG_NAME" -f body="$notes" >/dev/null
  else
    gh api --method POST "$repo/releases" -f tag_name="$TAG_NAME" -f target_commitish="$GITHUB_SHA" -f name="$TAG_NAME" \
      -F draft=false -F prerelease=$prerelease -f body="$notes" >/dev/null
  fi
  say "Published the GitHub release for $TAG_NAME. Hex checksum $checksum matches the tagged build."
}

# Print a GET response, or nothing on HTTP 404. Return 1 on any other failure.
read_gh() {
  local err out
  err=$(mktemp)
  if out=$(gh api "$@" 2>"$err"); then
    rm -f "$err"
    printf '%s\n' "$out"
  elif grep -q 'HTTP 404' "$err"; then
    rm -f "$err"
  else
    cat "$err" >&2
    rm -f "$err"
    return 1
  fi
}

# Stop when a stage cannot be read. Every other outcome exits 0.
unreadable() {
  echo "Cannot read the $1 stage for $TAG_NAME." >&2
  exit 1
}

stages='[]'
stage() {
  stages=$(jq -c --arg stage "$1" --arg state "$2" --arg value "$3" \
    '. + [{stage: $stage, state: $state, value: $value}]' <<<"$stages")
}

# Report each stage with the value read, then the one safe next step from the
# runbook. Sends only GET requests and needs neither HEX_API_KEY nor approval.
status() {
  local pr merged="" commit="" ci="" tag_sha main_sha release state="" public="" checksum="" docs="" kind
  local next who="a maintainer" finish=false expires="" expiry="" upload package

  pr=$(read_gh "$repo/pulls?state=closed&base=main&head=${GITHUB_REPOSITORY%%/*}:release/$TAG_NAME&per_page=1") ||
    unreadable "release PR"
  pr=$(jq -c '.[0] // empty' <<<"${pr:-[]}")
  if [[ -n "$pr" && "$(jq -r '.merged_at // ""' <<<"$pr")" != "" ]]; then
    merged=$(jq -r '"#\(.number)"' <<<"$pr")
    commit=$(jq -r .merge_commit_sha <<<"$pr")
    stage "release PR" merged "$merged at $commit"
  else
    stage "release PR" "not merged" "${pr:+$(jq -r '"#\(.number)"' <<<"$pr")}"
  fi

  tag_sha=$(read_gh "$repo/git/ref/tags/$TAG_NAME" --jq .object.sha) || unreadable tag
  commit=${commit:-$tag_sha}
  if [[ -n "$commit" ]]; then
    ci=$(read_gh "$repo/actions/workflows/ci.yml/runs?event=push&branch=main&head_sha=$commit&per_page=1" |
      jq -r --arg sha "$commit" '.workflow_runs[0] | select(.head_sha == $sha) |
        if .status == "completed" then .conclusion else .status end // empty') || unreadable "push CI"
  fi
  stage "push CI" "${ci:-none}" "$commit"
  if [[ -z "$tag_sha" ]]; then
    stage tag none ""
  else
    stage tag "$([[ "$tag_sha" == "$commit" ]] && echo "on release commit" || echo "elsewhere")" "$tag_sha"
  fi

  main_sha=$(read_gh "$repo/branches/main" --jq .commit.sha) || unreadable main
  stage main "$([[ -n "$commit" && "$main_sha" == "$commit" ]] && echo "on release commit" || echo moved)" "$main_sha"

  release=$(github_release) || unreadable "GitHub release"
  [[ -z "$release" ]] || state=$(state_of "$release")
  upload=$(field state) || unreadable "upload record"
  expires=$(field expires) || unreadable "upload record"
  package=$(field package) || unreadable "upload record"
  if [[ "$upload" == staged ]]; then
    package=$(package_checksum package <<<"$state") || unreadable "upload record"
    expiry=$(expiry_state "$expires") || unreadable "upload record"
  fi
  if [[ -z "$state" ]]; then
    stage "upload record" none ""
  elif [[ "$expiry" == expired ]]; then
    stage "upload record" "$upload, expired" "expires $expires"
  else
    stage "upload record" "$upload" "${expires:+expires $expires}"
  fi

  public=$(hex_release) || unreadable Hex
  if [[ -n "$public" ]]; then
    checksum=$(package_checksum checksum <<<"$public") || unreadable Hex
    stage Hex public "$version, checksum $checksum"
  else
    stage Hex "not public" "$version"
  fi

  if [[ -z "$package" || -z "$checksum" ]]; then
    stage "staged checksum" "not compared" "$package"
  elif [[ "$package" == "$checksum" ]]; then
    stage "staged checksum" matches "$checksum"
  else
    stage "staged checksum" differs "$package"
  fi

  if [[ -n "$public" ]]; then
    docs=$(jq -r '.docs_html_url // ""' <<<"$public")
    if [[ "$(jq -r .has_docs <<<"$public")" == true && -n "$docs" ]] && curl -sSfL -o /dev/null "$docs"; then
      stage HexDocs served "$docs"
    else
      docs=""
      stage HexDocs "not served" ""
    fi
  else
    stage HexDocs "not public" ""
  fi

  if [[ -z "$release" ]]; then
    kind=none
    stage "GitHub release" none ""
  else
    kind=$(jq -r 'if .draft then "draft" else "published" end' <<<"$release")
    stage "GitHub release" "$kind" "$(jq -r '"tag_name \(.tag_name), prerelease \(.prerelease)"' <<<"$release")"
  fi

  # Check the public artifacts before reporting success. Once publication
  # finishes, main can advance without invalidating the release.
  local publish="Run the publish operation with dry_run=false and approve the hex deployment."
  local stuck="No workflow run can finish $TAG_NAME. The release commit is $commit, but main is at $main_sha. Do not run publish again."

  if [[ -n "$public" && -n "$package" && "$package" != "$checksum" ]]; then
    next="Investigate the checksum difference before changing anything. Never replace a public version."
  elif [[ -n "$tag_sha" && "$tag_sha" != "$commit" ]]; then
    next="No workflow run can finish $TAG_NAME. Investigate the tag at $tag_sha and the release commit $commit. Do not move the tag."
  elif [[ "$kind" == published && -z "$tag_sha" ]]; then
    next="Investigate the missing tag for the published GitHub release $TAG_NAME."
  elif [[ -z "$merged" ]]; then
    if [[ -n "$public" || -n "$release" || -n "$tag_sha" ]]; then
      next="Verify the merged release PR for $TAG_NAME before changing anything."
    else
      next="Prepare the release PR and merge it after its checks pass."
    fi
  elif [[ "$upload" == staged ]] && ! draft_matches "$commit" "$release"; then
    next="Investigate the draft target. It must match the release commit $commit before approval or publication."
  elif [[ -n "$public" && -z "$docs" ]]; then
    next="Check why HexDocs does not serve $version, then run status again."
  elif [[ -n "$public" && "$kind" == published ]]; then
    next="Nothing. $TAG_NAME is released on Hex, HexDocs and GitHub." who=nobody
  elif [[ -z "$public" && "$kind" == published ]]; then
    next="GitHub lists $TAG_NAME but Hex has no public $version. Investigate before you publish."
  elif [[ "$ci" != success ]]; then
    next="Check push CI on $commit. Run status again after it passes."
    if [[ "$main_sha" != "$commit" ]]; then next="$stuck $next"; fi
  elif [[ "$main_sha" != "$commit" && -n "$public" ]]; then
    next="$stuck Check that $TAG_NAME points to the release commit and that its build matches checksum $checksum, then publish the GitHub release by hand with tag_name $TAG_NAME. Update the draft if one exists, so exactly one release remains."
    who="a maintainer with write access"
  elif [[ "$main_sha" != "$commit" ]]; then
    next="$stuck Check Hex for a pending upload before preparing a new release from main."
  elif [[ -n "$public" ]]; then
    next="$publish It verifies Hex and publishes the GitHub release without uploading." who=@mikehostetler finish=true
  elif [[ "$expiry" == pending ]]; then
    next="Compare the package SHA-256 $package. Approve the staged release on Hex at $(field url) before $expires. Then run status again."
    who=@mikehostetler finish=true
  elif [[ "$expiry" == expired ]]; then
    next="Confirm on Hex that nothing is pending or public. Then delete the draft release for $TAG_NAME and run the publish operation again to upload once more."
    finish=true
  elif [[ -n "$state" ]]; then
    next="The recorded upload is $upload. Check Hex for a staged or public version. Delete the draft release for $TAG_NAME only if Hex has neither."
  elif [[ -n "$release" ]]; then
    next="A GitHub release for $TAG_NAME exists without an upload record, but Hex has no public $version. Investigate before you publish."
  else
    next="$publish" who=@mikehostetler finish=true
  fi

  local report
  report=$(jq -c --arg tag "$TAG_NAME" --arg next "$next" --arg who "$who" --argjson finish "$finish" \
    '{tag: $tag, stages: ., next_step: {action: $next, who: $who, workflow_can_finish: $finish}}' <<<"$stages")
  if [[ "${1:-}" == --json ]]; then
    echo "$report"
  else
    jq -r '"Release status for \(.tag)",
      (.stages[] | "- \(.stage): \(.state)\(if .value == "" then "" else " (\(.value))" end)"),
      "Next: \(.next_step.action)", "Who: \(.next_step.who)"' <<<"$report" | tee -a "$summary"
  fi
}

case "${1:-}" in
  plan) : "${GITHUB_SHA:?}"; plan ;;
  record) : "${GITHUB_SHA:?}"; record "$2" "$3" ;;
  complete) : "${GITHUB_SHA:?}"; complete ;;
  status) status "${2:-}" ;;
  *) exit 2 ;;
esac
