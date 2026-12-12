#!/bin/zsh
# Opens the Antigravity CLI (agy) in a Terminal window. Change the folder on the next line to start somewhere else.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$HOME" || exit 1
exec agy
