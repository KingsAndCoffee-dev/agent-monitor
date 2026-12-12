#!/bin/zsh
# Brings an app to the front. Usage: focus.sh "Claude"
[ -n "$1" ] && open -a "$1"
