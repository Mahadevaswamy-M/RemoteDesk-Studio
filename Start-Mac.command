#!/bin/zsh
set -u

project_dir="$(cd "$(dirname "$0")" && pwd)"
server_dir="$project_dir/server"
agent_dir="$project_dir/agent"
python_bin="$agent_dir/.venv/bin/python"
server_pid=""

finish() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
}
trap finish EXIT INT TERM

cd "$project_dir"
for program in node npm python3; do
  if ! command -v "$program" >/dev/null 2>&1; then
    echo "$program is missing. Install Node.js and Python 3, then open this launcher again."
    read -r "?Press Enter to close..."
    exit 1
  fi
done

if ! pgrep -x mongod >/dev/null 2>&1; then
  echo "MongoDB is not running. Start it before pairing the phone."
  echo "Homebrew command: brew services start mongodb-community"
fi

if [[ ! -d "$server_dir/node_modules" ]]; then
  echo "Installing server packages..."
  (cd "$server_dir" && npm ci --no-audit --no-fund) || exit 1
fi

if [[ ! -x "$python_bin" ]]; then
  echo "Creating the Mac desktop-agent environment..."
  python3 -m venv "$agent_dir/.venv" || exit 1
fi

if [[ ! -f "$agent_dir/.venv/mac-ready" ]]; then
  "$python_bin" -m pip install -r "$agent_dir/requirements.txt" || exit 1
  touch "$agent_dir/.venv/mac-ready"
fi

if [[ -z "${OPENAI_API_KEY:-}" ]]; then
  read -rs "OPENAI_API_KEY?OpenAI API key (hidden, press Enter to skip AI generation): "
  echo
  export OPENAI_API_KEY
fi

echo "Starting RemoteDesk server..."
(cd "$server_dir" && node server.js) &
server_pid=$!

for attempt in {1..20}; do
  if curl -fsS http://127.0.0.1:5000/health >/dev/null 2>&1; then
    break
  fi
  sleep 0.4
done

if ! curl -fsS http://127.0.0.1:5000/health >/dev/null 2>&1; then
  echo "The RemoteDesk server could not start."
  read -r "?Press Enter to close..."
  exit 1
fi

open http://localhost:5000
echo
echo "Approve VIEW or CONTROL below. Keep this window open."
echo "On the first run, allow Terminal in Privacy & Security > Screen Recording and Accessibility."
cd "$agent_dir"
"$python_bin" agent.py

read -r "?RemoteDesk stopped. Press Enter to close..."
