#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
cp branding/oaflix-android-launcher.png App/Assets.xcassets/AppIcon.appiconset/AppIcon.png
cp branding/oaflix-android-launcher.png App/Assets.xcassets/Brand.imageset/brand.png
xcodegen generate
