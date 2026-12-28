#!/bin/bash
# Builds once, then runs independent parts side by side. Each part is killed after LIMIT seconds,
# so a hang shows up as a named failure instead of a stuck terminal.
unset SDKROOT
cd "$(dirname "$0")/.."
LIMIT=60
DD=build/DerivedData; OUT=build/test-logs; rm -rf "$OUT"; mkdir -p "$OUT"

xcodebuild -project Potok.xcodeproj -scheme Potok -derivedDataPath "$DD" build-for-testing >"$OUT/build.log" 2>&1 \
  || { grep -E 'error:|FAILED' "$OUT/build.log" | sort -u; exit 1; }
RUN="$(ls -t "$DD"/Build/Products/*.xctestrun | head -1)"

PARTS=("model:LinkTests DiagnosisTests TrashPlanTests FormatTests LanguageTests LibraryTests"
  "storage:EngineTests/missingFilesDoNotOverwriteResumeState() EngineTests/verifyWhilePausedStaysPaused() EngineTests/writeErrorCanBeRetried()"
  "transfer:EngineTests/downloadsFromAPeerAndSurvivesRestart()"
  "magnet:EngineTests/magnetPreviewThenOnlyChosenFiles()"
  "control:EngineTests/pauseResumeAndDetails() EngineTests/rejectsGarbage()")

run_part() {
  local name="${1%%:*}" only=(); for t in ${1#*:}; do only+=("-only-testing:PotokTests/$t"); done
  xcodebuild test-without-building -xctestrun "$RUN" -destination 'platform=macOS,arch=arm64' "${only[@]}" >"$OUT/$name.log" 2>&1 &
  local pid=$! waited=0
  while kill -0 $pid 2>/dev/null; do
    [ $waited -ge $LIMIT ] && { kill $pid; echo "✘ part '$name' hung for ${LIMIT}s" >>"$OUT/$name.log"; wait $pid 2>/dev/null; return 1; }
    sleep 1; waited=$((waited + 1))
  done
  wait $pid
}

pids=(); for p in "${PARTS[@]}"; do run_part "$p" & pids+=($!); done
status=0; for i in "${!pids[@]}"; do wait "${pids[$i]}" || status=1; done
grep -hE '✘|✔ (Test|Suite) |error:' "$OUT"/{model,storage,transfer,magnet,control}.log | sort -u
exit $status
