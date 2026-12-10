#!/bin/bash
# Runs every simulation testbench on this branch and saves each output to tests/results/.
#   ./tests/run_all_tests.sh
# Skips the Vbuddy scripts (need the Vbuddy) and the Linux sims (too long; see linux/README.md).
cd "$(dirname "$(realpath "$0")")/.."      # repo root
R=tests/results
rm -rf $R && mkdir -p $R
SUMMARY=$R/summary.md
{
  echo "# Test results"
  echo
  echo "Branch \`$(git branch --show-current)\`, commit \`$(git rev-parse --short HEAD)\`, run $(date '+%Y-%m-%d %H:%M')"
  echo
  echo "| Testbench | Result | Log |"
  echo "|---|---|---|"
} > $SUMMARY

pass=0; fail=0
run() {   # run <script>: runs it from its own folder, logs to tests/results/<path>.log
  s=$1; log=$R/$(echo "${s%.sh}" | tr '/' '_').log
  printf '%-55s ' "$s"
  ( cd "$(dirname "$s")" && bash "./$(basename "$s")" ) 2>&1 | sed -u 's/\x1b\[[0-9;]*[mK]//g; s/\x1b(B//g' > $log
  st=${PIPESTATUS[0]}
  if [[ $st -eq 0 ]] && ! grep -qE '\[  FAILED  \]|\b[1-9][0-9]* failed|Error:|Aborted' $log; then
    echo PASS; ((pass++)); echo "| \`$s\` | PASS | [log](${log#tests/results/}) |" >> $SUMMARY
  else
    echo FAIL; ((fail++)); echo "| \`$s\` | **FAIL** | [log](${log#tests/results/}) |" >> $SUMMARY
  fi
}

run tb/doit.sh
for s in $(find tests -name 'run_*.sh' -o -name 'verify_*.sh' | grep -v -e vbuddy -e run_all_tests | sort); do run $s; done

echo >> $SUMMARY; echo "**$pass passed, $fail failed**" >> $SUMMARY
echo; echo "$pass passed, $fail failed (summary: $SUMMARY)"
[[ $fail -eq 0 ]]
