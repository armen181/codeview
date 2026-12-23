"""Runs in its own network space: VPN server, a page on 10.99.7.1:8080, and a
unix socket to the VPN server for relay.py outside."""
import asyncio, os, subprocess, sys, time, threading, http.server
D=sys.argv[1]
subprocess.run(['ip','link','set','lo','up'],check=True)
v=subprocess.Popen(['openvpn','--config',D+'/server.conf','--log',D+'/server.log'])
hits=open(D+'/hits.log','a',buffering=1)
class H(http.server.BaseHTTPRequestHandler):
    protocol_version='HTTP/1.1'
    def log_message(self,*a): pass
    def do_GET(self):
        p=self.path.split('?')[0]
        print('%.2f'%time.time(),p,self.client_address[1],file=hits)
        b=b'ok'
        if p=='/page': b=b'<!doctype html><title>t</title><body style="font-size:40px">page <span id=n>0</span><textarea></textarea><script>let n=0;setInterval(()=>fetch("/tick").then(r=>r.text()).then(()=>document.getElementById("n").textContent=++n),1000)</script>'
        self.send_response(200); self.send_header('Content-Type','text/html'); self.send_header('Content-Length',str(len(b))); self.end_headers(); self.wfile.write(b)
def web():
    while True:
        try: s=http.server.ThreadingHTTPServer(('10.99.7.1',8080),H); break
        except OSError: time.sleep(.3)
    s.serve_forever()
threading.Thread(target=web,daemon=True).start()
async def pipe(r,w):
    try:
        while (b:=await r.read(65536)): w.write(b); await w.drain()
    except Exception: pass
    finally: w.close()
async def conn(r,w):
    r2,w2=await asyncio.open_connection('127.0.0.1',21194); await asyncio.gather(pipe(r,w2),pipe(r2,w))
async def main():
    s=await asyncio.start_unix_server(conn,D+'/vpn.sock'); await s.serve_forever()
try: asyncio.run(main())
finally: v.terminate()
