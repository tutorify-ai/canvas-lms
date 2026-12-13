#!/usr/bin/env bash
# Tests for .gitlab/ci/ecr-tag-guard.sh with a stub `aws` on PATH (no AWS access needed).
# Run: bash .gitlab/ci/test-ecr-tag-guard.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
guard="$here/ecr-tag-guard.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin"
# The stub records its arguments and answers according to $work/mode.
cat > "$work/bin/aws" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$STUB_DIR/args"
case "$(cat "$STUB_DIR/mode")" in
  exists)   printf '{"imageDetails":[{"imageTags":["x"]}]}\n'; exit 0 ;;
  notfound) echo "An error occurred (ImageNotFoundException) when calling the DescribeImages operation: The image with imageId {imageTag:'x'} does not exist" >&2; exit 254 ;;
  denied)   echo "An error occurred (AccessDeniedException) when calling the DescribeImages operation: not authorized" >&2; exit 254 ;;
  nocode)   echo "Could not connect to the endpoint URL" >&2; exit 255 ;;
esac
STUB
chmod +x "$work/bin/aws"
export STUB_DIR="$work"
export PATH="$work/bin:$PATH"

pass=0
fail=0
check() { # check <name> <expected exit> <expected output fragment> -- <guard args...>
  local name="$1" want_rc="$2" want_out="$3"
  shift 4
  local out rc
  out="$(bash "$guard" "$@" 2>&1)"
  rc=$?
  if [ "$rc" -eq "$want_rc" ] && [[ "$out" == *"$want_out"* ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL $name: rc=$rc (want $want_rc), output: $out"
  fi
}

echo notfound > "$work/mode"
check "missing argument" 1 "image_tag is required" --
check "empty tag" 1 "image_tag is required" -- ""
check "space and bang" 1 "invalid image_tag" -- "bad tag!"
check "leading dot" 1 "invalid image_tag" -- ".hidden"
check "slash" 1 "invalid image_tag" -- "a/b"
check "129 chars" 1 "invalid image_tag" -- "$(printf 'a%.0s' $(seq 1 129))"
rm -f "$work/args"
check "invalid tag never calls aws" 1 "invalid image_tag" -- "bad tag!"
if [ -e "$work/args" ]; then fail=$((fail + 1)); echo "FAIL: aws called for an invalid tag"; else pass=$((pass + 1)); fi

echo exists > "$work/mode"
check "tag already in ECR" 1 "tag 2026-05-20.143 already exists in tutorify/canvas-lms" -- "2026-05-20.143"

echo notfound > "$work/mode"
check "new tag" 0 "" -- "gitlab-proof-ae172fa"
check "128 chars ok" 0 "" -- "$(printf 'a%.0s' $(seq 1 128))"
args="$(cat "$work/args")"
want="ecr describe-images --repository-name tutorify/canvas-lms --image-ids imageTag="
if [[ "$args" == *"$want"* ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: aws args: $args"; fi

echo denied > "$work/mode"
check "access denied" 1 "AccessDeniedException" -- "gitlab-proof-ae172fa"

echo nocode > "$work/mode"
check "error without a code" 1 "Could not connect" -- "gitlab-proof-ae172fa"

echo "ecr-tag-guard tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
