#!/usr/bin/env bash
# Decide which packages to build.
#
# A package is built when:
#   - its directory changed in the pushed commits (EVENT=push), or
#   - it is named in FORCE (workflow_dispatch), or
#   - its git source is an r0-zero repository whose head moved since the
#     commit recorded in .ci/heads.
# A tracked source with no recorded head is only recorded (seeded), not built,
# so turning the pipeline on does not rebuild everything at once.
#
# The target pkgrel is chosen so the new package is always newer than the one
# in phyOS-repo: the PKGBUILD's own version is kept when it is already newer,
# otherwise pkgrel is the repo's pkgrel plus one.
#
# Environment:
#   EVENT    push | schedule | workflow_dispatch
#   BEFORE   first commit before the push (EVENT=push)
#   AFTER    last pushed commit (EVENT=push)
#   FORCE    space separated package directories to build
#   REPO_DB  path to phyOS-repo.db.tar.gz from phyOS-repo master
#   OUT      output directory
# Writes:
#   $OUT/matrix.json  {"include":[{"dir","pkgrel","head","reason"}]}
#   $OUT/seeds        "<dir> <commit>" lines to add to .ci/heads
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

: "${EVENT:?}" "${REPO_DB:?}" "${OUT:?}"
mkdir -p "$OUT"
: >"$OUT/seeds"
entries="$OUT/entries"
: >"$entries"

repo_versions="$OUT/repo-versions"
db_versions "$REPO_DB" >"$repo_versions"

changed_dirs=""
if [[ "$EVENT" == push && -n "${BEFORE:-}" && "${BEFORE}" != 0000000000000000000000000000000000000000 ]]; then
	changed_files="$(git -C "$TOP_DIR" diff --name-only "$BEFORE" "${AFTER:?}")"
	changed_dirs="$(list_package_dirs | while read -r d; do
		grep -q "^$d/" <<<"$changed_files" && printf '%s\n' "$d"
	done || true)"
fi

in_list() {
	local needle="$1" hay="$2" x
	for x in $hay; do [[ "$x" == "$needle" ]] && return 0; done
	return 1
}

# Echo the target pkgrel for a directory, or fail when the PKGBUILD is older
# than the published package. With only_if_newer=1 (the PKGBUILD changed and
# nothing else), a PKGBUILD that equals the published version was already
# built by hand, so return 2 and build nothing.
target_pkgrel() {
	local dir="$1" only_if_newer="$2" name ver rel epoch built mine
	read -r name ver rel epoch < <(pkg_version "$dir")
	built="$(lookup_version "$repo_versions" "$name")"
	if [[ -z "$built" ]]; then
		printf '%s\n' "$rel"
		return 0
	fi
	# pkgver() rewrites the version at build time; publish checks it instead.
	if grep -q '^pkgver()' "$TOP_DIR/$dir/PKGBUILD"; then
		printf '%s\n' "$rel"
		return 0
	fi
	mine="$(full_version "$ver" "$rel" "$epoch")"
	local cmp
	cmp="$(vercmp "$mine" "$built")"
	if ((cmp > 0)); then
		printf '%s\n' "$rel"
		return 0
	fi
	if ((cmp == 0 && only_if_newer)); then
		echo "$dir: $mine is already published" >&2
		return 2
	fi
	local built_ver="${built%-*}" built_rel="${built##*-}" mine_ver="$ver"
	[[ "$epoch" != 0 ]] && mine_ver="$epoch:$ver"
	if [[ "$built_ver" == "$mine_ver" ]]; then
		next_pkgrel "$built_rel"
		return 0
	fi
	echo "::warning::$dir: PKGBUILD $mine is older than the published $built; fix pkgver by hand" >&2
	return 1
}

for dir in $(list_package_dirs); do
	reason=""
	head=""
	in_list "$dir" "$changed_dirs" && reason="PKGBUILD changed"
	in_list "$dir" "${FORCE:-}" && reason="${reason:+$reason, }forced"

	read -r url branch < <(pkg_git_source "$dir"; echo)
	repo="$(tracked_repo_name "${url:-}")"
	if [[ -n "$repo" ]] && ! is_excluded "$repo"; then
		ref="${branch:+refs/heads/$branch}"
		if head="$(git ls-remote "$url" "${ref:-HEAD}" 2>/dev/null | awk 'NR==1{print $1}')" && [[ -n "$head" ]]; then
			recorded="$(recorded_head "$dir")"
			if [[ -z "$recorded" ]]; then
				[[ -z "$reason" ]] && printf '%s %s\n' "$dir" "$head" >>"$OUT/seeds"
			elif [[ "$recorded" != "$head" ]]; then
				reason="${reason:+$reason, }$repo ${recorded:0:7}..${head:0:7}"
			fi
		else
			echo "::warning::$dir: cannot read $url ${branch:-HEAD}; not tracked this run" >&2
			head=""
		fi
	fi

	[[ -n "$reason" ]] || continue
	only_if_newer=0
	[[ "$reason" == "PKGBUILD changed" ]] && only_if_newer=1
	if ! rel="$(target_pkgrel "$dir" "$only_if_newer")"; then
		continue
	fi
	jq -nc --arg dir "$dir" --arg pkgrel "$rel" --arg head "$head" --arg reason "$reason" \
		'{dir: $dir, pkgrel: $pkgrel, head: $head, reason: $reason}' >>"$entries"
	echo "build $dir (pkgrel $rel): $reason"
done

jq -sc '{include: .}' "$entries" >"$OUT/matrix.json"
sed 's/^/seed /' "$OUT/seeds"
