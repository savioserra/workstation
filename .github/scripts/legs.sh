#!/bin/sh
# Leg reads: the drvPath of every check and every configuration the flake
# emits, for the template machine and, when captured, this machine
# (`hosts/local`). Exit 1 on any leg that does not evaluate.
# | Set | Read |
# | --- | --- |
# | `checks.<system>` | `<name>.drvPath` |
# | `homeConfigurations` | `<key>.activationPackage.drvPath` |
# | `nixosConfigurations` | `<key>.config.system.build.toplevel.drvPath` |
# | `darwinConfigurations` | `<key>.system.drvPath` |
set -u
repo_root=$(CDPATH='' cd -P "$(dirname "$0")/../.." && pwd -P)
flake=git+file://$repo_root
err=$(mktemp)
fails=$(mktemp)
trap 'rm -f "$err" "$fails"' EXIT

nx() {
	nix --extra-experimental-features 'nix-command flakes' "$@"
}

# fail <label>: report the last error lines and record the label
fail() {
	printf 'FAIL %s\n' "$1"
	tail -n 3 "$err"
	printf '%s\n' "$1" >>"$fails"
}

# names <out file> <label> <installable> [override args]: the attribute names,
# one per line; none for an output the flake does not provide, a failure for
# any other error
names() {
	out=$1
	label=$2
	shift 2
	if nx eval --raw "$@" --apply 'set: builtins.concatStringsSep "" (map (n: n + "\n") (builtins.attrNames set))' >"$out" 2>"$err"; then
		return 0
	fi
	: >"$out"
	grep -q 'does not provide attribute' "$err" || fail "$label"
}

# read_leg <label> <installable> [override args]
read_leg() {
	label=$1
	shift
	if nx eval --raw "$@" >/dev/null 2>"$err"; then
		printf 'ok %s\n' "$label"
	else
		fail "$label"
	fi
}

# legs_for <machine label> [override args]
legs_for() {
	machine=$1
	shift
	for set in homeConfigurations nixosConfigurations darwinConfigurations; do
		case $set in
		homeConfigurations) attr=activationPackage.drvPath ;;
		nixosConfigurations) attr=config.system.build.toplevel.drvPath ;;
		darwinConfigurations) attr=system.drvPath ;;
		esac
		names "$err.keys" "$machine $set" "$flake#$set" "$@"
		while IFS= read -r key; do
			[ -n "$key" ] || continue
			read_leg "$machine $set.$key" "$flake#$set.\"$key\".$attr" "$@"
		done <"$err.keys"
		rm -f "$err.keys"
	done
}

system=$(nx eval --impure --raw --expr builtins.currentSystem)
names "$err.checks" "checks.$system" "$flake#checks.$system"
while IFS= read -r check; do
	[ -n "$check" ] || continue
	read_leg "check $check" "$flake#checks.$system.$check.drvPath"
done <"$err.checks"
rm -f "$err.checks"

legs_for template
if [ -f "$repo_root/hosts/local/machine.json" ]; then
	legs_for local --override-input machine-files "path:$repo_root/hosts/local"
fi

if [ -s "$fails" ]; then
	printf 'legs: %s failed\n' "$(wc -l <"$fails" | tr -d ' ')" >&2
	exit 1
fi
printf 'legs: OK\n'
