#!/usr/bin/env bash
# Publish one tagged version to Hex at most once, then create its GitHub release.
#
#   plan              Print "upload" only when no earlier run uploaded this version.
#   record LOG STATUS Save what `mix hex.publish` reported in the draft release.
#   complete          Verify the public package, docs and tag, then publish the release.
#
# A draft GitHub release for the tag records each upload attempt. Hex keeps a
# staged release private until approval, so the draft is the only record that
# an upload happened. A retry never uploads while the draft exists.
set -euo pipefail

: "${TAG_NAME:?}" "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}"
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

# Print the GitHub release for the tag, including a draft, or nothing.
github_release() {
  gh api "$repo/releases?per_page=100" --paginate |
    jq -c --arg tag "$TAG_NAME" '.[] | select(.tag_name == $tag)' | head -n 1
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
    gh api --method PATCH "$repo/releases/$id" -F draft=false -F prerelease=$prerelease \
      -f name="$TAG_NAME" -f body="$notes" >/dev/null
  else
    gh api --method POST "$repo/releases" -f tag_name="$TAG_NAME" -f target_commitish="$GITHUB_SHA" -f name="$TAG_NAME" \
      -F draft=false -F prerelease=$prerelease -f body="$notes" >/dev/null
  fi
  say "Published the GitHub release for $TAG_NAME. Hex checksum $checksum matches the tagged build."
}

case "${1:-}" in
  plan) plan ;;
  record) record "$2" "$3" ;;
  complete) complete ;;
  *) exit 2 ;;
esac
