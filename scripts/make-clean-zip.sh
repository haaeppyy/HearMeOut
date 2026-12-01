#!/usr/bin/env bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_path="${1:-${project_root}/../HearMeOut-shareable.zip}"
output_dir="$(cd "$(dirname "$output_path")" && pwd)"
output_name="$(basename "$output_path")"

rm -f "$output_path"

cd "$project_root"
zip -rq "$output_path" . \
  -x ".git/*" \
     ".kilo/*" \
     "backend/supabase/.temp/*" \
     "**/xcuserdata/*" \
     "**/.DS_Store" \
     ".DS_Store" \
     "**/__MACOSX/*" \
     "$output_name"

echo "Created: $output_path"
