#!/bin/bash
# Base variant: undo the fix, then check both files are master's (582791860) blobs.
set -eu
git apply -R e2e/pr17589/fix.patch
test "$(git hash-object src/platform/macos.rs)" = 9ba3bd441986ed14f733cf1e77c6c36c1aeb9c15
test "$(git hash-object src/ipc/auth.rs)" = 3266e8d9835a25d0b2d5671562a4a5a2d252c005
git diff --stat
