#!/usr/bin/env bash
# Run all of the kit's tests: bash tests/run-all.sh
cd "$(dirname "$0")/.." || exit 1
rc=0
for t in tests/test-*.sh skills/*/tests/test-*.sh; do
  echo "== $t"; bash "$t" || rc=1
done
[ $rc -eq 0 ] && echo "ALL PASS" || echo "SOME FAILED"
exit $rc
