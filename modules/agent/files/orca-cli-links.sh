#!/bin/sh
# The teardown of Orca's CLI links: `orca` and `orca-ide` in ~/.local/bin,
# written by Orca's server, removed when they point at a store copy of the
# app; any other file there stays.
set -u
for name in orca orca-ide; do
	link=$HOME/.local/bin/$name
	[ -L "$link" ] || continue
	case $(readlink "$link") in
	/nix/store/*-orca-app-*)
		rm -f -- "$link"
		echo "workstation: removed $link (Orca's CLI link)"
		;;
	esac
done
