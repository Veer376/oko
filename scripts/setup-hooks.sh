#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
git config --local core.hooksPath .githooks
printf 'Project Git hooks activated at .githooks\n'
