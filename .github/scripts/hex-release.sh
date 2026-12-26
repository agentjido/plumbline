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
now() { echo "${NOW:-$(date -u +%s)}"; }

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

  if [[ -z "$public" ]]; then
    case "$(field state)" in
      staged)
        local url expires
        url=$(field url)
        expires=$(field expires)
        if (($(date -u -d "$expires" +%s) <= $(now))); then
          fail "The staged release expired at $expires. Delete the draft release for $TAG_NAME, then publish again."
        fi
        {
          echo "### Hex approval needed for $TAG_NAME"
          echo
          echo "- Approve: $url"
          echo "- Expires: $expires"
          echo "- Package SHA-256: \`$(field package)\`"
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

  checksum=$(jq -r .checksum <<<"$public")
  local_checksum=$(mix hex.build 2>&1 | sed -n 's/^Package checksum: \([0-9a-f]\{64\}\)$/\1/p')
  [[ "$checksum" == "$local_checksum" ]] ||
    fail "Hex checksum $checksum differs from the tagged build $local_checksum."
  if [[ -n "$(field package)" && "$(field package)" != "$checksum" ]]; then
    fail "Hex checksum $checksum differs from the staged package $(field package)."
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
  local next who finish=true expires=""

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
    ci=$(read_gh "$repo/actions/workflows/ci.yml/runs?event=push&branch=main&head_sha=$commit&per_page=1" \
      --jq '.workflow_runs[0] | .conclusion // .status // empty') || unreadable "push CI"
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
  expires=$(field expires)
  if [[ -z "$state" ]]; then
    stage "upload record" none ""
  elif [[ -n "$expires" ]] && (($(date -u -d "$expires" +%s) <= $(now))); then
    stage "upload record" "$(field state), expired" "expires $expires"
  else
    stage "upload record" "$(field state)" "${expires:+expires $expires}"
  fi

  public=$(hex_release) || unreadable Hex
  if [[ -n "$public" ]]; then
    checksum=$(jq -r .checksum <<<"$public")
    stage Hex public "$version, checksum $checksum"
  else
    stage Hex "not public" "$version"
  fi

  if [[ -z "$(field package)" || -z "$checksum" ]]; then
    stage "staged checksum" "not compared" "$(field package)"
  elif [[ "$(field package)" == "$checksum" ]]; then
    stage "staged checksum" matches "$checksum"
  else
    stage "staged checksum" differs "$(field package)"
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

  # The publish job runs only while the release commit is the tip of main.
  local runnable=false
  [[ -n "$commit" && "$main_sha" == "$commit" && (-z "$tag_sha" || "$tag_sha" == "$commit") ]] && runnable=true
  local publish="Run the publish operation with dry_run=false and approve the hex deployment."
  local stuck="No workflow run can finish $TAG_NAME: publish needs the release commit ${commit:-(none)} at the tip of main and under the tag, and main is at $main_sha. Do not run publish again."

  if [[ -n "$public" && "$kind" == published ]]; then
    next="Nothing. $TAG_NAME is released on Hex, HexDocs and GitHub." who=nobody finish=false
  elif [[ -n "$public" && "$(field package)" != "" && "$(field package)" != "$checksum" ]]; then
    next="Investigate the checksum difference before changing anything. Never replace a public version." who="a maintainer"
    finish=false
  elif [[ -n "$public" && -z "$docs" ]]; then
    next="Wait for HexDocs to serve $version, then run status again." who="a maintainer"
  elif [[ -n "$public" && "$runnable" == true ]]; then
    next="$publish It verifies Hex and publishes the GitHub release without uploading." who=@mikehostetler
  elif [[ -n "$public" ]]; then
    next="$stuck Check that $TAG_NAME points to the release commit and that its build matches checksum $checksum, then publish the GitHub release by hand with tag_name $TAG_NAME. Update the draft if one exists, so exactly one release remains."
    who="a maintainer with write access" finish=false
  elif [[ "$(field state)" == staged && -n "$expires" ]] && (($(date -u -d "$expires" +%s) > $(now))); then
    next="Approve the staged release on Hex at $(field url) before $expires and compare the package SHA-256 $(field package). Then run status again."
    who=@mikehostetler
  elif [[ "$(field state)" == staged ]]; then
    next="Confirm on Hex that nothing is pending or public. Then delete the draft release for $TAG_NAME"
    if [[ "$runnable" == true ]]; then
      next+=" and run the publish operation again to upload once more."
    else
      next+=". $stuck Prepare a new release."
      finish=false
    fi
    who="a maintainer"
  elif [[ -n "$state" ]]; then
    next="The recorded upload is $(field state). Check Hex for a staged or public version. Delete the draft release for $TAG_NAME only if Hex has neither."
    who="a maintainer" finish=false
  elif [[ -n "$release" ]]; then
    next="A GitHub release for $TAG_NAME exists without an upload record, but Hex has no public $version. Investigate before you publish."
    who="a maintainer" finish=false
  elif [[ -z "$merged" ]]; then
    next="Prepare the release PR and merge it after its checks pass." who="a maintainer" finish=false
  elif [[ "$ci" != success ]]; then
    next="Wait for push CI to pass on $commit, then run status again." who="a maintainer"
  elif [[ "$runnable" == true ]]; then
    next="$publish" who=@mikehostetler
  else
    next="$stuck Prepare a new release from main." who="a maintainer" finish=false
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
