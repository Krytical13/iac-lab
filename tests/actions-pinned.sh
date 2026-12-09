#!/usr/bin/env bash
# Checks that every action in .github/workflows is pinned to a full commit and
# names the version of that commit in a comment, like this:
#   uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
# A tag can be moved to other code by whoever controls the action's repository.
# A commit cannot. Needs nothing but grep.
set -u
cd "$(dirname "$0")/.." || exit 1
lines=$(grep -HnE '^\s*(-\s*)?uses:' .github/workflows/*.yml)
bad=$(echo "$lines" | grep -vE 'uses: [A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$')
if [ -n "$bad" ]; then
  echo "actions-pinned: these lines do not name a commit and a version:"
  echo "$bad" | sed 's/^/  /'
  exit 1
fi
echo "actions-pinned: PASS ($(echo "$lines" | wc -l) uses lines, each pinned to a commit)"
