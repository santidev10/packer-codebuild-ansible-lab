#!/usr/bin/env bash
# Usage: ./scripts/publish.sh <bucket-name> [version]
# Uploads (1) the "offline drop" zip and (2) the lab source zip CodeBuild reads.
set -euo pipefail
BUCKET="${1:?bucket name required}"
VERSION="${2:-1.0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"

# 1) Offline drop: a tiny site
mkdir -p "$TMP/site"
echo "<html><body><h1>Packer Lab</h1><p>Drop version ${VERSION}</p></body></html>" > "$TMP/site/index.html"
(cd "$TMP/site" && python3 -m zipfile -c "$TMP/site.zip" .)
aws s3 cp "$TMP/site.zip" "s3://${BUCKET}/drops/site-${VERSION}.zip"

# 2) Lab source (buildspec.yml must be at the zip root)
(cd "$ROOT" && python3 -m zipfile -c "$TMP/lab.zip" buildspec.yml packer ansible scripts)
aws s3 cp "$TMP/lab.zip" "s3://${BUCKET}/source/lab.zip"

echo "Done. Start the build with:"
echo "  aws codebuild start-build --project-name packer-lab-build \\"
echo "    --environment-variables-override name=PKR_VAR_drop_key,value=drops/site-${VERSION}.zip,type=PLAINTEXT"
