# Shared helpers for the phyOS package pipeline. Source this file; do not run it.
#
# Everything here reads PKGBUILDs by sourcing them in a subshell, so the
# caller's environment is never touched.

CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOP_DIR="$(dirname "$CI_DIR")"

# Owner whose repositories are tracked for automatic rebuilds.
TRACKED_OWNER="r0-zero"

# Print every package directory (relative to TOP_DIR) that holds a PKGBUILD,
# minus OLD/ and anything listed in .ci/exclude.
list_package_dirs() {
	(cd "$TOP_DIR" && find . -name PKGBUILD -not -path './OLD/*' -not -path './.git/*' -printf '%h\n') |
		sed 's|^\./||' | sort | while read -r dir; do
		is_excluded "$dir" || printf '%s\n' "$dir"
	done
}

# True when a directory or a source repository name is listed in .ci/exclude.
is_excluded() {
	local key="$1"
	grep -vE '^\s*(#|$)' "$CI_DIR/exclude" | grep -qxF "$key"
}

# Print "<url> <branch>" for the git source a PKGBUILD tracks, or nothing when
# it has no git source. An empty branch means the remote's default branch.
# Sources pinned to a tag or commit are not tracked.
pkg_git_source() {
	local dir="$1"
	(
		cd "$TOP_DIR/$dir" || exit 1
		set +eu
		# shellcheck disable=SC1091
		source ./PKGBUILD >/dev/null 2>&1
		# _ci_ names: PKGBUILDs set url, branch and friends themselves.
		local _ci_s _ci_url _ci_frag _ci_branch
		for _ci_s in "${source[@]}"; do
			[[ "$_ci_s" == *::* ]] && _ci_s="${_ci_s#*::}"
			[[ "$_ci_s" == git+* ]] || continue
			_ci_url="${_ci_s#git+}"
			_ci_frag=""
			[[ "$_ci_url" == *#* ]] && _ci_frag="${_ci_url#*#}" && _ci_url="${_ci_url%%#*}"
			case "$_ci_frag" in
			"") _ci_branch="" ;;
			branch=*) _ci_branch="${_ci_frag#branch=}" ;;
			*) exit 0 ;;
			esac
			printf '%s %s\n' "$_ci_url" "$_ci_branch"
			exit 0
		done
		# Some PKGBUILDs clone in prepare() instead of using source=().
		local _ci_line _ci_arg _ci_next=0
		_ci_line="$(declare -f prepare 2>/dev/null | grep -m1 'git clone')" || exit 0
		_ci_line="${_ci_line#*git clone }"
		_ci_line="${_ci_line%;}"
		eval "set -- $_ci_line"
		_ci_url="" _ci_branch=""
		for _ci_arg in "$@"; do
			if ((_ci_next)); then
				_ci_branch="$_ci_arg"
				_ci_next=0
			elif [[ "$_ci_arg" == -b || "$_ci_arg" == --branch ]]; then
				_ci_next=1
			elif [[ -z "$_ci_url" && "$_ci_arg" == https://* ]]; then
				_ci_url="$_ci_arg"
			fi
		done
		[[ -n "$_ci_url" ]] && printf '%s %s\n' "$_ci_url" "$_ci_branch"
	)
}

# Repository name ("pdwm") of a GitHub URL, or nothing if it is not owned by
# TRACKED_OWNER.
tracked_repo_name() {
	local url="${1%/}"
	url="${url%.git}"
	case "$url" in
	https://github.com/"$TRACKED_OWNER"/*) printf '%s\n' "${url##*/}" ;;
	esac
}

# Print "<first pkgname> <pkgver> <pkgrel> <epoch>" of a PKGBUILD. The first
# pkgname is the name looked up in the repo database.
pkg_version() {
	local dir="$1"
	(
		cd "$TOP_DIR/$dir" || exit 1
		set +eu
		# shellcheck disable=SC1091
		source ./PKGBUILD >/dev/null 2>&1
		local base="${pkgname[0]}"
		printf '%s %s %s %s\n' "$base" "$pkgver" "$pkgrel" "${epoch:-0}"
	)
}

# Print every pkgname of a PKGBUILD, one per line.
pkg_names() {
	local dir="$1"
	(
		cd "$TOP_DIR/$dir" || exit 1
		set +eu
		# shellcheck disable=SC1091
		source ./PKGBUILD >/dev/null 2>&1
		printf '%s\n' "${pkgname[@]}"
	)
}

# Full version string as pacman writes it: [epoch:]pkgver-pkgrel.
full_version() {
	local ver="$1" rel="$2" epoch="${3:-0}"
	if [[ "$epoch" != 0 ]]; then
		printf '%s:%s-%s\n' "$epoch" "$ver" "$rel"
	else
		printf '%s-%s\n' "$ver" "$rel"
	fi
}

# Next pkgrel after $1, keeping zero padding ("07" -> "08", "1" -> "2").
next_pkgrel() {
	local main="${1%%.*}"
	printf "%0${#main}d\n" $((10#$main + 1))
}

# Replace pkgrel= in a PKGBUILD.
set_pkgrel() {
	local dir="$1" rel="$2"
	sed -i -E "s/^pkgrel=.*/pkgrel=$rel/" "$TOP_DIR/$dir/PKGBUILD"
}

# Read "<name> <version>" lines from a pacman repo database (.db.tar.gz).
db_versions() {
	local db="$1" desc name ver
	local tmp
	tmp="$(mktemp -d)"
	tar -xzf "$db" -C "$tmp"
	for desc in "$tmp"/*/desc; do
		name="$(awk '/^%NAME%$/{getline; print; exit}' "$desc")"
		ver="$(awk '/^%VERSION%$/{getline; print; exit}' "$desc")"
		printf '%s %s\n' "$name" "$ver"
	done
	rm -rf "$tmp"
}

# Version of one package in a "<name> <version>" list file, or nothing.
lookup_version() {
	local list="$1" name="$2"
	awk -v n="$name" '$1 == n { print $2; exit }' "$list"
}

# Recorded source head for a directory from .ci/heads, or nothing.
recorded_head() {
	local dir="$1"
	[[ -f "$CI_DIR/heads" ]] || return 0
	awk -v d="$dir" '$1 == d { print $2; exit }' "$CI_DIR/heads"
}
