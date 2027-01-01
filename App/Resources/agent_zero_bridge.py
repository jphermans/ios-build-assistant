#!/usr/bin/env python3
"""
Agent Zero <-> OpenAI chat-completions bridge for iOS Build Assistant.

iOS Build Assistant's "External Agent / HTTP (SSE)" transport speaks the
OpenAI /v1/chat/completions wire format. Agent Zero does not: its HTTP API is
a Flask surface (POST /api/api_message with an X-API-KEY header, login/CSRF
for the web UI, Socket.IO for streaming). This bridge closes that gap:

    iOS Build Assistant  --OpenAI/SSE-->  bridge  --/api/api_message-->  Agent Zero

Works against a LAN Agent Zero (http://192.168.x.x:port) and against a remote
VPS Agent Zero (https://your-host, self-signed certificate option, or an SSH
port-forward URL). Stdlib only - no pip installs needed.

Run:    python3 agent_zero_bridge.py        (config from config.json / env)
Stop:   Ctrl-C, or ./stop.sh when started via ./start.sh
"""

import argparse
import json
import os
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib import request as urlrequest
from urllib import error as urlerror
from urllib.parse import urlsplit

CURL = None if os.environ.get("BRIDGE_NO_CURL") else shutil.which("curl")

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

DEFAULTS = {
    # Agent Zero server base URL. LAN: http://192.168.188.110:30080
    # VPS:   https://a0.example.com  (reverse proxy) or an SSH forward
    #        URL like http://127.0.0.1:50002 after
    #        ssh -L 50002:127.0.0.1:50001 user@vps
    "agent_zero_url": "http://192.168.188.110:30080",
    # Agent Zero API key - the token shown in Agent Zero Settings as the
    # MCP/API token. Sent as X-API-KEY on /api/api_message. NEVER put this in
    # a prompt or a project file; keep it in config.json (chmod 600).
    "api_key": "",
    # Local port the bridge listens on (preset URL in the app:
    # http://127.0.0.1:50001/v1/chat/completions)
    "port": 50001,
    # Bind address. 127.0.0.1 = only this Mac. Use 0.0.0.0 to share the
    # bridge on your LAN (requires bridge_token).
    "bind": "127.0.0.1",
    # Optional shared secret: when set, requests must carry
    # "Authorization: Bearer <bridge_token>".
    "bridge_token": "",
    # Total seconds to wait for one Agent Zero run. iOS Build Assistant
    # caps a single prompt run at 300 s on its side; other clients may run
    # longer.
    "timeout_seconds": 3600,
    # SSE keepalive interval while the agent is thinking.
    "keepalive_seconds": 15,
    # Verify the upstream TLS certificate. Set false for a VPS behind a
    # self-signed certificate.
    "verify_tls": True,
    # Agent Zero context lifetime in hours (contexts are per request and
    # auto-cleaned after this).
    "lifetime_hours": 24,
    # Optional Agent Zero agent profile / project for every request.
    "agent_profile": "",
    "project_name": "",
}

ENV_KEYS = {
    "agent_zero_url": "AGENT_ZERO_URL",
    "api_key": "AGENT_ZERO_API_KEY",
    "port": "BRIDGE_PORT",
    "bind": "BRIDGE_BIND",
    "bridge_token": "BRIDGE_TOKEN",
    "timeout_seconds": "BRIDGE_TIMEOUT",
    "keepalive_seconds": "BRIDGE_KEEPALIVE",
    "verify_tls": "BRIDGE_VERIFY_TLS",
    "lifetime_hours": "AGENT_ZERO_LIFETIME_HOURS",
    "agent_profile": "AGENT_ZERO_PROFILE",
    "project_name": "AGENT_ZERO_PROJECT",
}

CONFIG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "config.json")


def load_config():
    cfg = dict(DEFAULTS)
    if os.path.exists(CONFIG_PATH):
        try:
            with open(CONFIG_PATH, "r", encoding="utf-8") as fh:
                cfg.update({k: v for k, v in json.load(fh).items() if k in cfg})
        except (ValueError, OSError) as exc:
            print(f"[config] ignoring unreadable config.json: {exc}", file=sys.stderr)
    for key, env in ENV_KEYS.items():
        raw = os.environ.get(env)
        if raw is None:
            continue
        if isinstance(cfg[key], bool):
            cfg[key] = raw.strip().lower() not in ("0", "false", "no", "off")
        elif isinstance(cfg[key], int):
            try:
                cfg[key] = int(raw)
            except ValueError:
                pass
        else:
            cfg[key] = raw
    return cfg


CFG = load_config()

# ---------------------------------------------------------------------------
# Agent Zero upstream client
# ---------------------------------------------------------------------------


def normalized_base(raw):
    base = (raw or "").strip().rstrip("/")
    path = urlsplit(base).path.rstrip("/")
    if path.endswith("/api/api_message"):
        base = base[: -len("api/api_message")].rstrip("/")
    elif path.endswith("/api"):
        base = base[: -len("api")].rstrip("/")
    return base


def ssl_context():
    if CFG["agent_zero_url"].lower().startswith("https"):
        ctx = ssl.create_default_context()
        if not CFG["verify_tls"]:
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
        return ctx
    return None


def _cfg_escape(value):
    return value.replace("\\", "\\\\").replace('"', '\\"')


def http_request(method, url, headers, data, timeout):
    """
    One upstream HTTP call -> (status, body_text).

    Prefers curl when available: macOS Local Network privacy can block
    Python sockets to LAN hosts (errno 65 "No route to host") while curl and
    the app itself connect fine. Secrets travel through a chmod-600 curl
    config file, never on the command line (argv is visible in `ps`).
    Falls back to urllib when curl is absent.
    """
    if CURL:
        lines = [f'url = "{_cfg_escape(url)}"', f"request = {method}"]
        for name, value in headers.items():
            lines.append(f'header = "{_cfg_escape(name)}: {_cfg_escape(value)}"')
        if not CFG["verify_tls"] and url.lower().startswith("https"):
            lines.append("insecure")
        with tempfile.NamedTemporaryFile("w", suffix=".curlcfg", delete=False) as tf:
            tf.write("\n".join(lines) + "\n")
            cfg_path = tf.name
        try:
            cmd = [CURL, "-sS", "--connect-timeout", str(min(15, timeout)),
                   "-m", str(int(timeout)), "-K", cfg_path, "-w", "\n%{http_code}"]
            if data is not None:
                cmd += ["--data-binary", "@-"]
            try:
                proc = subprocess.run(cmd, input=data or b"", capture_output=True,
                                      timeout=int(timeout) + 15)
            except subprocess.TimeoutExpired:
                return 504, "upstream request timed out"
            out = proc.stdout.decode("utf-8", "replace")
            err = proc.stderr.decode("utf-8", "replace").strip()
            if proc.returncode != 0 and not out.strip():
                raise RuntimeError(f"curl failed: {err or 'exit %d' % proc.returncode}")
            body, _, code = out.rpartition("\n")
            try:
                status = int(code.strip() or 0)
            except ValueError:
                status = 502
            if status == 0:
                # curl could not get any HTTP response (connection refused,
                # upstream down, network unreachable). Report the curl error
                # so "Agent Zero HTTP 0:" with no detail never appears.
                return 503, f"connection failed: {err or 'no HTTP response from the Agent Zero server'}"
            return status, body
        finally:
            try:
                os.unlink(cfg_path)
            except OSError:
                pass

    # urllib fallback (localhost / public-internet upstreams)
    req = urlrequest.Request(url, data=data, method=method)
    for name, value in headers.items():
        req.add_header(name, value)
    try:
        with urlrequest.urlopen(req, timeout=timeout, context=ssl_context()) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")
    except urlerror.HTTPError as exc:
        try:
            return exc.code, exc.read().decode("utf-8", "replace")
        except Exception:  # noqa: BLE001
            return exc.code, ""
    except urlerror.URLError as exc:
        raise RuntimeError(f"upstream unreachable: {exc.reason}") from exc


def upstream_url():
    return normalized_base(CFG["agent_zero_url"]) + "/api/api_message"


def upstream_health(timeout=5):
    """GET /api/health - no auth needed. Returns (ok, info_or_error)."""
    url = normalized_base(CFG["agent_zero_url"]) + "/api/health"
    try:
        status, body = http_request("GET", url, {"Accept": "application/json"}, None, timeout)
        if not (200 <= status < 300):
            return False, f"HTTP {status}: {body[:200]}"
        info = json.loads(body) if body else {}
        git = info.get("gitinfo", {}) if isinstance(info, dict) else {}
        return True, {"version": git.get("version"), "tag": git.get("tag")}
    except Exception as exc:  # noqa: BLE001 - report any transport failure
        return False, str(exc)


def call_agent_zero(message, box):
    """POST /api/api_message (X-API-KEY). Fills box with the result."""
    payload = {
        "message": message,
        "lifetime_hours": CFG["lifetime_hours"],
    }
    if CFG["agent_profile"]:
        payload["agent_profile"] = CFG["agent_profile"]
    if CFG["project_name"]:
        payload["project_name"] = CFG["project_name"]
    data = json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json", "Accept": "application/json"}
    if CFG["api_key"]:
        headers["X-API-KEY"] = CFG["api_key"]
    started = time.time()
    try:
        status, body = http_request("POST", upstream_url(), headers, data,
                                    CFG["timeout_seconds"])
    except Exception as exc:  # noqa: BLE001
        box["error"] = (502, f"Agent Zero unreachable: {exc}")
        return
    if not (200 <= status < 300):
        hint = ""
        if status in (401, 403):
            hint = " (check the api_key in config.json - the Agent Zero MCP/API token)"
        elif status == 503:
            hint = " - is the Agent Zero server still running? Restart it and retry."
        box["error"] = (status, f"{body[:400]}{hint}")
        return
    try:
        obj = json.loads(body)
    except ValueError:
        box["error"] = (502, f"Agent Zero returned non-JSON output: {body[:400]}")
        return
    box["result"] = obj
    box["context_id"] = obj.get("context_id") if isinstance(obj, dict) else None
    box["ms"] = int((time.time() - started) * 1000)
    delete_agent_chat(box["context_id"])


def delete_agent_chat(context_id):
    """Best-effort removal of the chat this request created in the Agent Zero
    UI (POST /api/api_terminate_chat). Every bridge request opens a fresh
    Agent Zero chat, so without cleanup one app task leaves one chat per
    round. Disable with AGENT_ZERO_DELETE_CHATS=0."""
    if not context_id:
        return
    if os.environ.get("AGENT_ZERO_DELETE_CHATS", "1").strip().lower() in ("0", "false", "no"):
        return
    try:
        status, _ = http_request(
            "POST", normalized_base(CFG["agent_zero_url"]) + "/api/api_terminate_chat",
            {"Content-Type": "application/json", "Accept": "application/json",
             **({"X-API-KEY": CFG["api_key"]} if CFG["api_key"] else {})},
            json.dumps({"context_id": context_id}).encode("utf-8"), 30)
        if 200 <= status < 300:
            print(f"chat {context_id} deleted in Agent Zero UI", flush=True)
        else:
            print(f"chat {context_id} could not be deleted (HTTP {status})", flush=True)
    except Exception as exc:  # noqa: BLE001
        print(f"chat {context_id} could not be deleted: {exc}", flush=True)


def extract_response(obj, depth=0):
    """Pull the agent's answer text out of the /api/api_message response."""
    if isinstance(obj, str):
        return obj
    if depth > 3:
        return json.dumps(obj)[:2000]
    if isinstance(obj, list):
        parts = [extract_response(p, depth + 1) for p in obj]
        return "\n".join(p for p in parts if p)
    if isinstance(obj, dict):
        for key in ("response", "text", "content", "result", "message", "output"):
            if key in obj:
                inner = extract_response(obj[key], depth + 1)
                if inner:
                    return inner
        return ""
    return str(obj) if obj is not None else ""


def message_content(msg):
    content = msg.get("content", "")
    if isinstance(content, str):
        return content
    if isinstance(content, list):  # multimodal parts
        return "\n".join(p.get("text", "") for p in content
                         if isinstance(p, dict) and p.get("type") == "text")
    return ""


def compose_agent_message(messages):
    """
    Flatten an OpenAI messages array into one Agent Zero message.
    iOS Build Assistant always sends a single user message that already
    contains the whole prompt (system contract + task), so the common path
    passes through untouched.
    """
    msgs = [m for m in messages if isinstance(m, dict)]
    user_msgs = [m for m in msgs if m.get("role") == "user"]
    systems = [message_content(m).strip() for m in msgs if m.get("role") == "system"]
    others = [m for m in msgs if m.get("role") not in ("system", "user")]

    if len(msgs) == 1 and user_msgs:
        return message_content(msgs[0])

    sections = []
    if systems:
        sections.append("Instructions:\n" + "\n\n".join(s for s in systems if s))
    if others:
        lines = []
        for m in others:
            role = (m.get("role") or "user").capitalize()
            text = message_content(m).strip()
            if text:
                lines.append(f"{role}: {text}")
        if lines:
            sections.append("Previous conversation:\n" + "\n\n".join(lines))
    if user_msgs:
        last = message_content(user_msgs[-1]).strip()
        if len(user_msgs) == 1:
            sections.append(last)
        else:
            earlier = [message_content(m).strip() for m in user_msgs[:-1]]
            if any(earlier):
                sections.append("Previous conversation:\n" +
                                "\n\n".join(f"User: {t}" for t in earlier if t))
            sections.append("Task:\n" + (last or ""))
    return "\n\n".join(s for s in sections if s.strip())


def completion_id():
    return "chatcmpl-bridge-" + uuid.uuid4().hex[:16]


# ---------------------------------------------------------------------------
# HTTP server (OpenAI-compatible surface)
# ---------------------------------------------------------------------------

CHAT_PATHS = {"/", "/chat/completions", "/v1/chat/completions"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"  # no Content-Length needed (SSE-friendly)
    server_version = "AgentZeroBridge/1.0"

    # -- helpers ------------------------------------------------------------

    def log(self, msg):
        stamp = time.strftime("%Y-%m-%d %H:%M:%S")
        print(f"[{stamp}] {msg}", flush=True)

    def log_message(self, fmt, *args):  # route BaseHTTPRequestHandler noise
        self.log("%s %s" % (self.address_string(), fmt % args))

    def send_json(self, status, obj, extra_headers=None):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        for name, value in (extra_headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def send_api_error(self, status, message):
        self.send_json(status, {"error": {"message": message, "type": "bridge_error",
                                          "code": status}})

    def check_bridge_token(self):
        token = CFG["bridge_token"]
        if not token:
            return True
        auth = self.headers.get("Authorization", "")
        return auth == f"Bearer {token}"

    def read_body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            return None
        return self.rfile.read(length)

    # -- routes ---------------------------------------------------------------

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/health":
            ok, info = upstream_health()
            self.send_json(200, {
                "ok": True,
                "bridge": "agent-zero-bridge",
                "listening": f"{CFG['bind']}:{CFG['port']}",
                "upstream": normalized_base(CFG["agent_zero_url"]),
                "api_key_set": bool(CFG["api_key"]),
                "upstream_ok": ok,
                "upstream_info": info,
            })
        elif path == "/v1/models":
            self.send_json(200, {"object": "list", "data": [
                {"id": "agent-zero", "object": "model", "owned_by": "agent-zero-bridge"}]})
        elif path in CHAT_PATHS:
            self.send_json(200, {"ok": True, "service": "agent-zero-bridge",
                                 "endpoint": "POST /v1/chat/completions",
                                 "upstream": normalized_base(CFG["agent_zero_url"])})
        else:
            self.send_json(404, {"error": {"message": f"unknown path {path}"}})

    def do_POST(self):
        path = urlsplit(self.path).path
        if path not in CHAT_PATHS:
            self.send_api_error(404, f"unknown path {path} - use /v1/chat/completions")
            return
        if not self.check_bridge_token():
            self.send_api_error(401, "invalid or missing bridge bearer token")
            return
        raw = self.read_body()
        if not raw:
            self.send_api_error(400, "empty request body")
            return
        try:
            body = json.loads(raw.decode("utf-8", "replace"))
        except ValueError as exc:
            self.send_api_error(400, f"invalid JSON body: {exc}")
            return
        messages = body.get("messages")
        if not isinstance(messages, list) or not messages:
            self.send_api_error(400, "messages array is required")
            return
        stream = bool(body.get("stream"))
        model = body.get("model") or "agent-zero"

        # iOS Build Assistant's Test Connection: non-streaming "Reply with OK."
        # with a 20 s budget. Answer fast, but verify the upstream for real.
        if not stream and compose_agent_message(messages).strip() == "Reply with OK.":
            self.handle_test_connection(model)
            return

        self.handle_chat(body, messages, stream, model)

    # -- handlers ------------------------------------------------------------

    def handle_test_connection(self, model):
        ok, info = upstream_health()
        if not ok:
            self.send_api_error(502, f"bridge is up, Agent Zero is not reachable: {info}")
            return
        version = info.get("version") or info.get("tag") or "unknown version"
        text = f"OK - Agent Zero {version} reachable via bridge"
        self.send_json(200, {
            "id": completion_id(),
            "object": "chat.completion",
            "created": int(time.time()),
            "model": model,
            "choices": [{"index": 0,
                         "message": {"role": "assistant", "content": text},
                         "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0},
        })
        self.log(f"test-connection OK (Agent Zero {version})")

    def handle_chat(self, body, messages, stream, model):
        message = compose_agent_message(messages)
        if not message.strip():
            self.send_api_error(400, "message text is empty")
            return
        box = {}
        worker = threading.Thread(target=call_agent_zero, args=(message, box), daemon=True)
        worker.start()

        if stream:
            self.stream_reply(worker, box, model)
        else:
            worker.join(CFG["timeout_seconds"] + 5)
            self.json_reply(box, model)

    def json_reply(self, box, model):
        if "error" in box:
            status, detail = box["error"]
            self.send_api_error(status, detail)
            return
        text = extract_response(box.get("result"))
        if not text.strip():
            self.send_api_error(502, "Agent Zero returned no response text")
            return
        self.send_json(200, {
            "id": completion_id(),
            "object": "chat.completion",
            "created": int(time.time()),
            "model": model,
            "choices": [{"index": 0,
                         "message": {"role": "assistant", "content": text},
                         "finish_reason": "stop"}],
            "usage": {"prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0},
        })
        self.log(f"completion {len(text)} chars ctx={box.get('context_id')} "
                 f"in {box.get('ms', '?')} ms")

    def stream_reply(self, worker, box, model):
        # 200 + headers first, then keepalive pings while the agent runs.
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()

        def send_event(obj):
            data = "data: " + json.dumps(obj) + "\n\n"
            self.wfile.write(data.encode("utf-8"))
            self.wfile.flush()

        def send_ping():
            self.wfile.write(b": ping\n\n")
            self.wfile.flush()

        try:
            send_event({"id": completion_id(), "object": "chat.completion.chunk",
                        "created": int(time.time()), "model": model,
                        "choices": [{"index": 0, "delta": {"role": "assistant"},
                                     "finish_reason": None}]})
            keepalive = max(1, int(CFG["keepalive_seconds"]))
            while worker.is_alive():
                worker.join(keepalive)
                if worker.is_alive():
                    send_ping()

            if "error" in box:
                status, detail = box["error"]
                send_event({"error": {"message": f"Agent Zero HTTP {status}: {detail}",
                                      "type": "bridge_error"}})
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
                self.log(f"stream aborted: {detail[:200]}")
                return

            text = extract_response(box.get("result"))
            if not text.strip():
                send_event({"error": {"message": "Agent Zero returned no response text",
                                      "type": "bridge_error"}})
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
                return

            # stream in line-ish chunks so Live agent output grows naturally
            for start in range(0, len(text), 1600):
                send_event({"id": completion_id(), "object": "chat.completion.chunk",
                            "created": int(time.time()), "model": model,
                            "choices": [{"index": 0, "delta": {"content": text[start:start + 1600]},
                                         "finish_reason": None}]})
            send_event({"id": completion_id(), "object": "chat.completion.chunk",
                        "created": int(time.time()), "model": model,
                        "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]})
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
            self.log(f"stream {len(text)} chars ctx={box.get('context_id')} "
                     f"in {box.get('ms', '?')} ms")
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
            # client (app Stop / closed window) disconnected - the Agent Zero
            # run finishes server-side; its context lives for lifetime_hours.
            self.log("stream: client disconnected mid-run")


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------


def main():
    parser = argparse.ArgumentParser(description="Agent Zero <-> OpenAI chat-completions bridge")
    parser.add_argument("--port", type=int, help="listen port (overrides config)")
    parser.add_argument("--bind", help="bind address (overrides config)")
    parser.add_argument("--url", help="Agent Zero base URL (overrides config)")
    parser.add_argument("--check", action="store_true",
                        help="probe Agent Zero /api/health and exit")
    args = parser.parse_args()

    if args.url:
        CFG["agent_zero_url"] = args.url
    if args.port:
        CFG["port"] = args.port
    if args.bind:
        CFG["bind"] = args.bind

    if args.check:
        ok, info = upstream_health(timeout=10)
        if ok:
            version = info.get("version") or info.get("tag") or "?"
            print(f"Agent Zero {version} reachable at {normalized_base(CFG['agent_zero_url'])}")
            return 0
        print(f"Agent Zero NOT reachable: {info}")
        return 1

    bind = CFG["bind"]
    if bind not in ("127.0.0.1", "localhost", "::1") and not CFG["bridge_token"]:
        print("Refusing to bind %s without a bridge_token (config.json or BRIDGE_TOKEN)."
              % bind, file=sys.stderr)
        return 2

    server = ThreadingHTTPServer((bind, int(CFG["port"])), Handler)
    server.daemon_threads = True
    print(f"agent-zero-bridge listening on http://{bind}:{CFG['port']}"
          f"  ->  {upstream_url()}", flush=True)
    print(f"  api_key: {'set' if CFG['api_key'] else 'NOT SET - set it in config.json'}"
          f" | tls verify: {CFG['verify_tls']}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nbye")
    return 0


if __name__ == "__main__":
    sys.exit(main())
