#!/usr/bin/env bash

set -euo pipefail

# Enable debugging with more comprehensive logging
LOG_FILE="$PWD/.claude/narrador/play.log"
echo "$(date): ============ Hook started ============" >> "$LOG_FILE" 2>&1
echo "$(date): Script path: $0" >> "$LOG_FILE" 2>&1
echo "$(date): Working directory: $(pwd)" >> "$LOG_FILE" 2>&1

# "WARNING: This script is executed as a Claude hook and will run code on your machine."
# "Please inspect all hook scripts (.claude/hans/play.sh and others) before use."
# "Running untrusted code can be dangerous and may compromise your system."
# "USE AT YOUR OWN RISK. The author is not liable for any damage, data loss, or security issues resulting from the use of this script."

# Claude Code hook script that extracts Claude's response and outputs completion notification
# Extracts the last Claude response, summarizes it via OpenAI, and plays it as audio

# Attempt to source .labs for credentials (script dir, current dir, or $HOME)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "$(date): Script directory: $SCRIPT_DIR" >> "$LOG_FILE" 2>&1

LABS_CANDIDATES=(
  "$SCRIPT_DIR/.labs"
  ".labs"
  "$HOME/.labs"
)

echo "$(date): Looking for .labs file in candidates: ${LABS_CANDIDATES[*]}" >> "$LOG_FILE" 2>&1

LABS_FOUND=false
for labs_file in "${LABS_CANDIDATES[@]}"; do
  echo "$(date): Checking for .labs file at: $labs_file" >> "$LOG_FILE" 2>&1
  if [[ -f "$labs_file" ]]; then
    echo "$(date): Found .labs file at: $labs_file" >> "$LOG_FILE" 2>&1
    set +u
    set -a
    # shellcheck disable=SC1090
    source "$labs_file"
    set +a
    set +u
    LABS_FOUND=true
    break
  fi
done

if [[ "$LABS_FOUND" == "false" ]]; then
  echo "$(date): WARNING: No .labs file found in any candidate location" >> "$LOG_FILE" 2>&1
fi

OPENAI_KEY="${OPENAI_API_KEY:-}"
OPENAI_MODEL="${OPENAI_MODEL:-gpt-4o-mini}"
ELEVENLABS_API_KEY="${ELEVENLABS_API_KEY:-}"
ELEVENLABS_VOICE_ID="${ELEVENLABS_VOICE_ID:-}"

echo "$(date): Environment variables loaded:" >> "$LOG_FILE" 2>&1
echo "$(date): - OPENAI_KEY exists: $([[ -n "$OPENAI_KEY" ]] && echo "yes (${#OPENAI_KEY} chars)" || echo "no")" >> "$LOG_FILE" 2>&1
echo "$(date): - OPENAI_MODEL: $OPENAI_MODEL" >> "$LOG_FILE" 2>&1
echo "$(date): - ELEVENLABS_API_KEY exists: $([[ -n "$ELEVENLABS_API_KEY" ]] && echo "yes (${#ELEVENLABS_API_KEY} chars)" || echo "no")" >> "$LOG_FILE" 2>&1
echo "$(date): - ELEVENLABS_VOICE_ID exists: $([[ -n "$ELEVENLABS_VOICE_ID" ]] && echo "yes ($ELEVENLABS_VOICE_ID)" || echo "no")" >> "$LOG_FILE" 2>&1

# Read hook data from stdin
HOOK_DATA=""
echo "$(date): Reading hook data from stdin..." >> "$LOG_FILE" 2>&1

if [[ ! -t 0 ]]; then
  # Read all stdin
  HOOK_DATA=$(cat)
  echo "$(date): Hook data received (${#HOOK_DATA} chars)" >> "$LOG_FILE" 2>&1
  echo "$(date): Hook data preview: ${HOOK_DATA:0:200}..." >> "$LOG_FILE" 2>&1
else
  echo "$(date): WARNING: No stdin data available" >> "$LOG_FILE" 2>&1
fi

if [[ -n "$HOOK_DATA" ]]; then
  TRANSCRIPT_PATH=$(echo "$HOOK_DATA" | jq -r '.transcript_path' 2>/dev/null || echo "")
  echo "$(date): Extracted transcript path: '$TRANSCRIPT_PATH'" >> "$LOG_FILE" 2>&1
else
  echo "$(date): ERROR: No hook data to process" >> "$LOG_FILE" 2>&1
  TRANSCRIPT_PATH=""
fi

# Extract Claude's response from the JSONL transcript
CLAUDE_RESPONSE=""
echo "$(date): Starting transcript processing..." >> "$LOG_FILE" 2>&1

if [[ -f "$TRANSCRIPT_PATH" ]]; then
  echo "$(date): Transcript file exists, size: $(wc -c < "$TRANSCRIPT_PATH") bytes" >> "$LOG_FILE" 2>&1
  echo "$(date): First few lines of transcript:" >> "$LOG_FILE" 2>&1
  head -3 "$TRANSCRIPT_PATH" >> "$LOG_FILE" 2>&1
  
  echo "$(date): Processing transcript with jq..." >> "$LOG_FILE" 2>&1
  # Use jq to process the entire file and get the last assistant message
  LAST_CLAUDE_MSG=$(cat "$TRANSCRIPT_PATH" | jq -s 'map(select(.type == "assistant" and .message.role == "assistant" and .message.content and (.message.content | type) == "array")) | last | .message.content[0].text // empty' -r 2>>"$LOG_FILE")
  
  if [[ -n "$LAST_CLAUDE_MSG" ]]; then
    CLAUDE_RESPONSE="$LAST_CLAUDE_MSG"
    echo "$(date): Successfully extracted Claude response (${#CLAUDE_RESPONSE} chars)" >> "$LOG_FILE" 2>&1
    echo "$(date): Claude response preview: ${CLAUDE_RESPONSE:0:200}..." >> "$LOG_FILE" 2>&1
  else
    echo "$(date): WARNING: jq returned empty result for Claude response" >> "$LOG_FILE" 2>&1
  fi
else
  echo "$(date): ERROR: Transcript file not found or not accessible: $TRANSCRIPT_PATH" >> "$LOG_FILE" 2>&1
  if [[ -n "$TRANSCRIPT_PATH" ]]; then
    echo "$(date): File permissions: $(ls -la "$TRANSCRIPT_PATH" 2>/dev/null || echo "cannot access file")" >> "$LOG_FILE" 2>&1
  fi
fi

# Fallback to empty if transcript parsing fails
if [[ -z "$CLAUDE_RESPONSE" ]]; then
  echo "$(date): Using fallback message: 'Task completed'" >> "$LOG_FILE" 2>&1
  CLAUDE_RESPONSE="Task completed"
fi

# Check if required commands are available
echo "$(date): Checking required commands..." >> "$LOG_FILE" 2>&1
for cmd in curl jq; do
  if command -v "$cmd" >/dev/null 2>&1; then
    echo "$(date): Command '$cmd' is available at: $(which "$cmd")" >> "$LOG_FILE" 2>&1
  else
    echo "$(date): ERROR: Required command '$cmd' is not installed" >> "$LOG_FILE" 2>&1
    echo "Error: '$cmd' is required but not installed." >&2
    exit 1
  fi
done

# Convert Claude's response to a summary using GPT-4
SIMPLE_MESSAGE="$CLAUDE_RESPONSE"
echo "$(date): Starting OpenAI processing..." >> "$LOG_FILE" 2>&1
echo "$(date): - OpenAI key available: $([[ -n "$OPENAI_KEY" ]] && echo "yes" || echo "no")" >> "$LOG_FILE" 2>&1
echo "$(date): - Claude response available: $([[ -n "$CLAUDE_RESPONSE" ]] && echo "yes" || echo "no")" >> "$LOG_FILE" 2>&1

if [[ -n "$OPENAI_KEY" && -n "$CLAUDE_RESPONSE" ]]; then
  echo "$(date): Creating OpenAI request body..." >> "$LOG_FILE" 2>&1
  OPENAI_BODY=$(jq -n \
    --arg model "$OPENAI_MODEL" \
    --arg response "$CLAUDE_RESPONSE" \
    '{
      model: $model,
      messages: [
        {
          role: "system",
          content: "Summarize the Claude AI assistant response into a clear, concise 1-2 sentence summary that captures what was accomplished or explained. Focus on the main action or result. translate to brazilian portuguese ALWAYS"
        },
        {
          role: "user",
          content: ("" + $response)
        }
      ],
      temperature: 0.3
    }')
  
  echo "$(date): OpenAI request body created (${#OPENAI_BODY} chars)" >> "$LOG_FILE" 2>&1
  echo "$(date): Making OpenAI API call..." >> "$LOG_FILE" 2>&1
  
  OPENAI_RESP=$(curl -sS -f -X POST "https://api.openai.com/v1/chat/completions" \
    -H "Authorization: Bearer ${OPENAI_KEY}" \
    -H "Content-Type: application/json" \
    --data "$OPENAI_BODY" 2>>"$LOG_FILE") || {
    echo "$(date): OpenAI API call failed with exit code $?" >> "$LOG_FILE" 2>&1
    OPENAI_RESP=""
  }

  if [[ -n "${OPENAI_RESP:-}" ]]; then
    echo "$(date): OpenAI response received (${#OPENAI_RESP} chars)" >> "$LOG_FILE" 2>&1
    echo "$(date): OpenAI response: $OPENAI_RESP" >> "$LOG_FILE" 2>&1
    
    CANDIDATE=$(printf '%s' "$OPENAI_RESP" | jq -r '.choices[0].message.content // empty' 2>>"$LOG_FILE")
    if [[ -n "$CANDIDATE" ]]; then
      SIMPLE_MESSAGE="$CANDIDATE"
      echo "$(date): Successfully extracted summary: $SIMPLE_MESSAGE" >> "$LOG_FILE" 2>&1
    else
      echo "$(date): WARNING: Could not extract content from OpenAI response" >> "$LOG_FILE" 2>&1
    fi
  else
    echo "$(date): WARNING: OpenAI request returned empty response" >> "$LOG_FILE" 2>&1
  fi
else
  echo "$(date): Skipping OpenAI processing - missing prerequisites" >> "$LOG_FILE" 2>&1
fi

# Function to play audio with fallbacks
play_audio() {
  local file="$1"
  echo "$(date): Attempting to play audio file: $file" >> "$LOG_FILE" 2>&1
  echo "$(date): File size: $(wc -c < "$file" 2>/dev/null || echo "unknown") bytes" >> "$LOG_FILE" 2>&1
  
  if command -v afplay >/dev/null 2>&1; then
    echo "$(date): Using afplay for audio playback" >> "$LOG_FILE" 2>&1
    afplay "$file"
  elif command -v ffplay >/dev/null 2>&1; then
    echo "$(date): Using ffplay for audio playback" >> "$LOG_FILE" 2>&1
    ffplay -autoexit -nodisp -loglevel error "$file" </dev/null >/dev/null 2>&1
  elif command -v mpg123 >/dev/null 2>&1; then
    echo "$(date): Using mpg123 for audio playback" >> "$LOG_FILE" 2>&1
    mpg123 -q "$file"
  elif command -v mpv >/dev/null 2>&1; then
    echo "$(date): Using mpv for audio playback" >> "$LOG_FILE" 2>&1
    mpv --really-quiet --no-video "$file" </dev/null >/dev/null 2>&1
  else
    echo "$(date): ERROR: No suitable audio player found" >> "$LOG_FILE" 2>&1
    return 1
  fi
  
  echo "$(date): Audio playback completed" >> "$LOG_FILE" 2>&1
}

# Function to generate and play TTS
play_tts() {
  local message="$1"
  echo "$(date): Starting TTS for message: '$message'" >> "$LOG_FILE" 2>&1
  
  local tmp_mp3="$(mktemp -t play.XXXXXX).mp3"
  echo "$(date): Created temp file: $tmp_mp3" >> "$LOG_FILE" 2>&1
  
  # Prepare JSON using jq to safely handle arbitrary message text
  local json_body=$(jq -n --arg text "$message" '{
    text: $text,
    model_id: "eleven_multilingual_v2",
    voice_settings: {
      stability: 0.35,
      similarity_boost: 0.85,
      style: 0.60,
      use_speaker_boost: true
    }
  }')
  
  echo "$(date): ElevenLabs request body created (${#json_body} chars)" >> "$LOG_FILE" 2>&1
  echo "$(date): Making ElevenLabs API call..." >> "$LOG_FILE" 2>&1
  
  if curl -sS -f -X POST "https://api.elevenlabs.io/v1/text-to-speech/${ELEVENLABS_VOICE_ID}?output_format=mp3_44100_128" \
    -H "xi-api-key: ${ELEVENLABS_API_KEY}" \
    -H "Content-Type: application/json" \
    -d "$json_body" \
    -o "$tmp_mp3" 2>>"$LOG_FILE"; then
    
    echo "$(date): ElevenLabs API call successful" >> "$LOG_FILE" 2>&1
    
    if ! play_audio "$tmp_mp3"; then
      echo "$(date): ERROR: Audio playback failed" >> "$LOG_FILE" 2>&1
      echo "Error: Could not play audio. Please install 'afplay', 'ffplay' (ffmpeg), 'mpg123', or 'mpv'." >&2
      rm -f "$tmp_mp3"
      return 1
    fi
    
    rm -f "$tmp_mp3"
    echo "$(date): TTS completed successfully, temp file cleaned up" >> "$LOG_FILE" 2>&1
    return 0
  else
    echo "$(date): ERROR: ElevenLabs API call failed" >> "$LOG_FILE" 2>&1
    echo "ElevenLabs API failed (likely rate limit). Skipping audio for: $message" >&2
    rm -f "$tmp_mp3"
    return 1
  fi
}

# Play the messages via ElevenLabs TTS if credentials are available
echo "$(date): Starting TTS playback phase..." >> "$LOG_FILE" 2>&1
echo "$(date): Final message to play: '$SIMPLE_MESSAGE'" >> "$LOG_FILE" 2>&1

if [[ -n "$ELEVENLABS_API_KEY" && -n "$ELEVENLABS_VOICE_ID" ]]; then
  echo "$(date): ElevenLabs credentials available, proceeding with TTS" >> "$LOG_FILE" 2>&1
  echo "Playing Claude's response summary via ElevenLabs TTS..."
  
  if play_tts "$SIMPLE_MESSAGE"; then
    echo "$(date): Summary audio completed successfully" >> "$LOG_FILE" 2>&1
    echo "Summary audio completed"
    sleep 2  # Small delay to avoid rate limits
    echo "$(date): Playing completion notification..." >> "$LOG_FILE" 2>&1
    echo "Playing completion notification..."
    
    if play_tts "Task completed successfully"; then
      echo "$(date): Completion notification played successfully" >> "$LOG_FILE" 2>&1
    else
      echo "$(date): Completion notification failed" >> "$LOG_FILE" 2>&1
    fi
  else
    echo "$(date): Summary audio failed" >> "$LOG_FILE" 2>&1
    echo "Failed to play summary audio due to API limits"
  fi
else
  echo "$(date): ElevenLabs credentials missing, skipping TTS" >> "$LOG_FILE" 2>&1
  echo "ElevenLabs credentials not found. Message saved to tmp.txt but not played."
  echo "To enable TTS, set ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID in your .labs file."
fi

echo "$(date): ============ Hook completed ============" >> "$LOG_FILE" 2>&1
