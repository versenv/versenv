#!/bin/sh
# tests/run.sh runs the offline tests. TEST_BASH selects the bash that runs the scripts under test.
set -e -u

cd "$(dirname "$0")"

err=0
./common_section_test.sh || err=$((err + 1))
./verify_test.sh || err=$((err + 1))
./update_test.sh || err=$((err + 1))
./self_update_test.sh || err=$((err + 1))
exit "${err}"
