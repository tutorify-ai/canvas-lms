#!/usr/bin/env bash
# Refuse a Canvas image tag that is malformed or already in ECR.
# tutorify/canvas-lms is a MUTABLE repo and dev runs a pinned tag, so a rebuild under an existing
# tag would silently replace a running image. Usage: ecr-tag-guard.sh <image_tag>
# Exit 0 only when the tag is valid and ECR answers ImageNotFoundException for it.
set -uo pipefail

repo="tutorify/canvas-lms"
tag="${1:-}"

if [ -z "$tag" ]; then
  echo "image_tag is required (Build > Run pipeline, input image_tag)"
  exit 1
fi
if ! [[ "$tag" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]]; then
  echo "invalid image_tag: $tag (allowed: ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}\$)"
  exit 1
fi

err="$(mktemp)"
trap 'rm -f "$err"' EXIT
if aws ecr describe-images --repository-name "$repo" --image-ids "imageTag=$tag" >/dev/null 2>"$err"; then
  echo "tag $tag already exists in $repo; tags are never reused, pick a new one"
  exit 1
fi
if grep -qF '(ImageNotFoundException)' "$err"; then
  echo "tag $tag is free in $repo"
  exit 0
fi
code="$(grep -oE '\([A-Za-z]+(Exception|Error)?\)' "$err" | head -1 | tr -d '()')"
echo "FAILED: describe-images for $repo:$tag: ${code:-$(head -c 300 "$err")}"
exit 1
