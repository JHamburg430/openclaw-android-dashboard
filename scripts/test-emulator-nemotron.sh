#!/usr/bin/env bash
set -euo pipefail

ANDROID_HOME="${ANDROID_HOME:-/home/john/.android-build/android-sdk}"
ADB="${ADB:-$ANDROID_HOME/platform-tools/adb}"
SERIAL="${SERIAL:-emulator-5554}"
TTS_WRAPPER="${TTS_WRAPPER:-/home/john/nodejs/lib/node_modules/openclaw/skills/sherpa-onnx-tts/bin/sherpa-onnx-tts}"
SHERPA_ONNX_RUNTIME_DIR="${SHERPA_ONNX_RUNTIME_DIR:-/home/john/.openclaw/tools/sherpa-onnx-tts/runtime}"
SHERPA_ONNX_MODEL_DIR="${SHERPA_ONNX_MODEL_DIR:-/home/john/.openclaw/tools/sherpa-onnx-tts/models/vits-piper-en_GB-jarvis-high}"
FIXTURE_DIR="$(mktemp -d /tmp/openclaw-nemotron-emulator.XXXXXX)"
SESSION_SLUG="nemotron-e2e-$(date +%s)"

export SHERPA_ONNX_RUNTIME_DIR SHERPA_ONNX_MODEL_DIR

if ! "$ADB" -s "$SERIAL" get-state 2>/dev/null | grep -q '^device$'; then
  echo "Android emulator $SERIAL is not connected. Run scripts/start-emulator.sh first." >&2
  exit 1
fi

synthesize() {
  local name="$1"
  local text="$2"
  node "$TTS_WRAPPER" -o "$FIXTURE_DIR/$name.wav" "$text"
  ffmpeg -hide_banner -loglevel error -y -i "$FIXTURE_DIR/$name.wav" \
    -ar 24000 -ac 1 -f s16le "$FIXTURE_DIR/$name.pcm"
}

synthesize sessions "What gateway sessions are running right now?"
synthesize followup "Tell me what those sessions are working on."

printf '%s\n' \
  '{' \
  '  "name": "Nemotron retained session awareness",' \
  '  "turns": [' \
  '    {' \
  '      "name": "live Gateway session inventory",' \
  '      "audio": "sessions.pcm",' \
  '      "requireToolCall": true,' \
  '      "expectedToolCalls": 1,' \
  '      "expectedForcedToolCalls": 0,' \
  '      "expectedToolResults": 1,' \
  '      "expectedTerminalToolResults": 1,' \
  '      "expectedAcknowledgementReplies": 0,' \
  '      "expectedAudioCompletions": 1,' \
  '      "transcriptIncludes": ["sessions"],' \
  '      "assistantIncludes": ["session"],' \
  '      "assistantExcludes": ["let me check that", "one moment while i look into that", "gameplay", "i am nemotron", "what would you like to talk about"]' \
  '    },' \
  '    {' \
  '      "name": "conversational session follow-up",' \
  '      "audio": "followup.pcm",' \
  '      "requireToolCall": true,' \
  '      "expectedToolCalls": 1,' \
  '      "expectedForcedToolCalls": 0,' \
  '      "expectedToolResults": 1,' \
  '      "expectedTerminalToolResults": 1,' \
  '      "expectedAcknowledgementReplies": 0,' \
  '      "expectedAudioCompletions": 1,' \
  '      "transcriptIncludes": ["sessions", "working"],' \
  '      "assistantIncludes": ["session"],' \
  '      "assistantExcludes": ["let me check that", "one moment while i look into that", "i am nemotron", "what would you like to talk about"]' \
  '    }' \
  '  ]' \
  '}' > "$FIXTURE_DIR/scenario.json"

OPENCLAW_EMULATOR_SESSION="$SESSION_SLUG" node scripts/connect-emulator-dashboard.mjs "$SERIAL"
dashboard_pid="$($ADB -s "$SERIAL" shell pidof ai.openclaw.dashboard | awk '{print $1}' | tr -d '\r')"
if [[ -z "$dashboard_pid" ]]; then
  echo "Dashboard process is not running on $SERIAL." >&2
  exit 1
fi
$ADB -s "$SERIAL" forward tcp:9223 "localabstract:webview_devtools_remote_${dashboard_pid}" >/dev/null

echo "Running emulator scenario in $SESSION_SLUG; fixtures retained at $FIXTURE_DIR"
TURN_TIMEOUT_MS="${TURN_TIMEOUT_MS:-150000}" node scripts/test-emulator-talk.mjs "$FIXTURE_DIR/scenario.json"
