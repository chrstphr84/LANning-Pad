#!/usr/bin/env python3
"""LAN scratchpad: one shared textarea, synced by polling."""
import http.server, json, os, threading

PORT = 8001
STORE = os.path.expanduser("~/.lanpad.txt")
lock = threading.Lock()
state = {"text": open(STORE).read() if os.path.exists(STORE) else "", "v": 0}

PAGE = b"""<!doctype html><meta charset=utf-8>
<meta name=viewport content="width=device-width"><title>pad</title>
<style>body{margin:0}textarea{box-sizing:border-box;width:100vw;height:100vh;
font:13px ui-monospace,monospace;padding:12px;border:0;outline:0}</style>
<textarea id=t autofocus spellcheck=false placeholder="Type or paste here..."></textarea>
<script>
const t=document.getElementById('t');let v=-1,dirty=false,timer;
t.oninput=()=>{dirty=true;clearTimeout(timer);timer=setTimeout(push,300)};
async function push(){
  const r=await fetch('/text',{method:'POST',body:t.value});
  v=(await r.json()).v;dirty=false}
async function pull(){
  if(dirty)return;
  try{const d=await (await fetch('/text')).json();
    if(!dirty&&d.v!==v){const s=t.selectionStart,e=t.selectionEnd;
      t.value=d.text;t.setSelectionRange(s,e);v=d.v}}catch(e){}}
setInterval(pull,1000);pull();
</script>"""

class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/text":
            with lock:
                body = json.dumps(state).encode()
            self._send(body, "application/json")
        else:
            self._send(PAGE, "text/html; charset=utf-8")

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        text = self.rfile.read(n).decode("utf-8", "replace")
        with lock:
            state["text"] = text
            state["v"] += 1
            with open(STORE, "w") as f:
                f.write(text)
            body = json.dumps({"v": state["v"]}).encode()
        self._send(body, "application/json")

    def _send(self, body, ctype):
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass

http.server.ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()