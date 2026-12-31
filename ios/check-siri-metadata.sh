#!/bin/bash
# Checks that Xcode registered the Siri actions and phrases in a built app. If their extraction fails, the build
# still succeeds and Siri just never learns about them.
# Usage: check-siri-metadata.sh path/to/AnythingLLM.app
set -euo pipefail

metadata="$1/Metadata.appintents/extract.actionsdata"
[ -f "$metadata" ] || { echo "error: no App Intents metadata in $1"; exit 1; }
for expected in AskAnythingLLMIntent StartVoiceChatIntent 'Ask ${applicationName}' 'Talk to ${applicationName}'; do
  grep -qF "$expected" "$metadata" || { echo "error: \"$expected\" is missing from the App Intents metadata"; exit 1; }
done
echo "Siri actions and phrases are registered"
