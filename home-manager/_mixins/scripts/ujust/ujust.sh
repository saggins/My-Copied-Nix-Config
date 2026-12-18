#!/usr/bin/env bash

# Run a recipe from the Nix-generated justfile; with no arguments, list them.
# Recipes run in the caller's directory, not the justfile's store path.
if [ "$#" -eq 0 ]; then
    set -- --list
fi

exec just --justfile "${UJUST_JUSTFILE}" --working-directory "${PWD}" "$@"
