#!/usr/bin/env bash
# Sign the built packages, add them to phyOS-repo and record what was built.
#
# Environment:
#   ARTIFACTS  directory with one subdirectory per built package dir; each holds
#              the *.pkg.tar.zst files and a "meta" file ("dir pkgrel head")
#   REPO_DIR   checkout of r0-zero/phyOS-repo master
#   GPGKEY     fingerprint of the signing key, already imported into gpg
#   SEEDS      file of "<dir> <commit>" lines to record without a build
# Writes:
#   $REPO_DIR has the new packages and a re-signed database (not committed)
#   .ci/heads and the PKGBUILDs' pkgrel are updated (not committed)
#   $PUBLISHED  "<dir> <name> <version>" lines for the commit messages
set -euo pipefail

# shellcheck source=lib.sh
source "$(dirname "$0")/lib.sh"

: "${ARTIFACTS:?}" "${REPO_DIR:?}" "${GPGKEY:?}" "${PUBLISHED:?}"
db="$REPO_DIR/x86_64/phyOS-repo.db.tar.gz"
: >"$PUBLISHED"

set_head() {
	local dir="$1" commit="$2" file="$CI_DIR/heads"
	[[ -n "$commit" ]] || return 0
	if awk -v d="$dir" '$1 == d { found = 1 } END { exit !found }' "$file"; then
		sed -i "s|^$dir .*|$dir $commit|" "$file"
	else
		printf '%s %s\n' "$dir" "$commit" >>"$file"
	fi
}

repo_versions="$(mktemp)"
db_versions "$db" >"$repo_versions"

new_files=()
shopt -s nullglob
for meta in "$ARTIFACTS"/*/meta; do
	pkgdir="$(dirname "$meta")"
	read -r dir rel head <"$meta"
	ok=1
	files=("$pkgdir"/*.pkg.tar.zst)
	if ((${#files[@]} == 0)); then
		echo "::error::$dir: no package was built"
		continue
	fi
	# Never let an old build overwrite a newer published package.
	for f in "${files[@]}"; do
		name="$(bsdtar -xOf "$f" .PKGINFO | awk -F' = ' '$1 == "pkgname" { print $2 }')"
		ver="$(bsdtar -xOf "$f" .PKGINFO | awk -F' = ' '$1 == "pkgver" { print $2 }')"
		built="$(lookup_version "$repo_versions" "$name")"
		if [[ -n "$built" ]] && (($(vercmp "$ver" "$built") <= 0)); then
			echo "::error::$dir: $name $ver is not newer than the published $built; not publishing"
			ok=0
		fi
	done
	((ok)) || continue
	for f in "${files[@]}"; do
		gpg --batch --yes --local-user "$GPGKEY" --detach-sign --no-armor "$f"
		cp -f "$f" "$f.sig" "$REPO_DIR/x86_64/"
		new_files+=("$REPO_DIR/x86_64/$(basename "$f")")
		name="$(bsdtar -xOf "$f" .PKGINFO | awk -F' = ' '$1 == "pkgname" { print $2 }')"
		ver="$(bsdtar -xOf "$f" .PKGINFO | awk -F' = ' '$1 == "pkgver" { print $2 }')"
		printf '%s %s %s\n' "$dir" "$name" "$ver" >>"$PUBLISHED"
	done
	set_pkgrel "$dir" "$rel"
	set_head "$dir" "$head"
done

if ((${#new_files[@]} > 0)); then
	# -R deletes the replaced package files, -s re-signs the database.
	repo-add --sign --key "$GPGKEY" --remove --verify "$db" "${new_files[@]}"
	gpg --verify "$db.sig" "$db"
fi

if [[ -n "${SEEDS:-}" && -f "$SEEDS" ]]; then
	while read -r dir commit; do
		[[ -n "$dir" ]] && set_head "$dir" "$commit"
	done <"$SEEDS"
fi

cat "$PUBLISHED"
