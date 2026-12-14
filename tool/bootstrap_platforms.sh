#!/usr/bin/env bash
set -euo pipefail

PLATFORMS="${1:-android,ios,windows,macos,linux}"
flutter create --platforms="$PLATFORMS" --project-name kasheer --org com.kasheer .

if [[ "$PLATFORMS" == *android* ]]; then
  python3 - <<'PY'
from pathlib import Path

manifest = Path("android/app/src/main/AndroidManifest.xml")
if not manifest.exists():
    raise SystemExit("Android manifest was not generated.")
text = manifest.read_text(encoding="utf-8")
permission = '<uses-permission android:name="android.permission.INTERNET"/>'
if permission not in text:
    anchor = "<application"
    if anchor not in text:
        raise SystemExit("Android manifest has no application element.")
    text = text.replace(anchor, f"    {permission}\n    {anchor}", 1)
    manifest.write_text(text, encoding="utf-8")
PY
fi
