#!/usr/bin/env bash
# repo-to-bare.sh — make ./<repo>.git bare copies of ./<repo>/.git, then drop the originals.

usage() {
  echo "Usage: $0 [OPTIONS]"
  echo ""
  echo "Convert repositories to bare repositories by renaming .git directories"
  echo ""
  echo "Options:"
  echo "  --help    Show this help message and exit"
  echo ""
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1"
      usage
      exit 1
      ;;
  esac
done

# GNU and recent BSD find accept depth bounds; older BSD find uses -depth n.
if find /dev/null -mindepth 2 -maxdepth 2 -print0 >/dev/null 2>&1; then
  FIND_CMD=(find . -mindepth 2 -maxdepth 2)
elif find /dev/null -depth 2 -print0 >/dev/null 2>&1; then
  FIND_CMD=(find . -depth 2)
else
  printf 'repo-to-bare.sh: find does not support selecting an exact depth\n' >&2
  exit 1
fi

while IFS= read -r -d '' dirname; do
  echo converting "$dirname":

  newname=$(dirname "$dirname").git

  cp -R "$dirname" "$newname"
  git -C "$newname" config core.bare true
done < <("${FIND_CMD[@]}" -type d -name .git -print0)


while IFS= read -r -d '' dirname; do
  rm -rf "$dirname"
done < <("${FIND_CMD[@]}" -type d -name .git -print0)
