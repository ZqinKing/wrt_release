#!/usr/bin/env bash
set -euo pipefail

destination=$1
cat >"$destination" <<'PYEOF'
#!/usr/bin/env python3
import json, os, sys

state_path = os.environ["FAKE_UCI_STATE"]
log_path = os.environ["FAKE_UCI_LOG"]

def load_state():
    if os.path.exists(state_path):
        with open(state_path, "r", encoding="utf-8") as fh:
            return json.load(fh)
    return {"committed": {}, "staged": {}}

def save_state(state):
    with open(state_path, "w", encoding="utf-8") as fh:
        json.dump(state, fh, sort_keys=True)

def log(entry):
    with open(log_path, "a", encoding="utf-8") as fh:
        fh.write(entry + "\n")

def strip_quotes(val):
    if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
        return val[1:-1]
    return val

def apply_op(state, line):
    line = line.strip()
    if not line:
        return
    if line.startswith("set "):
        rest = line[4:]
        key, val = rest.split("=", 1)
        state["staged"][key] = strip_quotes(val)
    elif line.startswith("delete "):
        key = line[7:].strip()
        state["staged"][key] = None

args = sys.argv[1:]
if args and args[0] == "-q":
    args = args[1:]

state = load_state()
cmd = args[0] if args else ""
if cmd == "get":
    key = args[1]
    if key in state["staged"]:
        val = state["staged"][key]
    else:
        val = state["committed"].get(key)
    if val is None:
        sys.exit(1)
    print(val)
elif cmd == "set":
    apply_op(state, "set " + args[1])
    save_state(state)
elif cmd == "delete":
    apply_op(state, "delete " + args[1])
    save_state(state)
elif cmd == "batch":
    for line in sys.stdin:
        apply_op(state, line)
    save_state(state)
elif cmd == "commit":
    pkg = args[1] if len(args) > 1 else ""
    log(f"commit:{pkg}")
    if os.environ.get("FAKE_UCI_FAIL_COMMIT") == "1":
        sys.exit(1)
    for k, v in list(state["staged"].items()):
        if not pkg or k.startswith(pkg + "."):
            if v is None:
                state["committed"].pop(k, None)
            else:
                state["committed"][k] = v
            state["staged"].pop(k, None)
    save_state(state)
elif cmd == "revert":
    pkg = args[1] if len(args) > 1 else ""
    log(f"revert:{pkg}")
    for k in list(state["staged"].keys()):
        if not pkg or k.startswith(pkg + "."):
            state["staged"].pop(k, None)
    save_state(state)
PYEOF
chmod +x "$destination"
