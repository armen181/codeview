"""Test relay in front of the test VPN server, only on 127.0.0.1.
21195: VPN connections. 21196: GET /config, /drop (cut, dial again works),
/close (cut and refuse), /open, /pages (how often the page was loaded),
/ticks (how often the page has asked for something since)."""
import asyncio, os, sys, time
D=sys.argv[1]; live=set(); openp=True; log=open(D+'/relay.log','a',buffering=1)
def say(*a): print('%.1f'%time.time(),*a,file=log)
async def pipe(r,w):
    try:
        while (b:=await r.read(65536)): w.write(b); await w.drain()
    except Exception: pass
    finally:
        w.close()
async def vpn(r,w):
    if not openp: say('refused'); w.transport.abort(); return
    say('dialed')
    try: r2,w2=await asyncio.open_unix_connection(D+'/vpn.sock')
    except OSError as e: say('no server',e); w.close(); return
    live.add(w); live.add(w2)
    await asyncio.gather(pipe(r,w2),pipe(r2,w)); live.discard(w); live.discard(w2); say('ended')
async def ctl(r,w):
    global openp
    p=(await r.readline()).split()[1].decode()
    while (await r.readline()).strip(): pass
    body=b'ok'
    if p=='/config': body=open(D+'/client.ovpn','rb').read()
    if p in('/drop','/close'):
        openp = p=='/drop'
        for x in list(live): x.transport.abort()
    if p=='/open': openp=True
    if p in('/pages','/ticks'):
        want=' /page ' if p=='/pages' else ' /tick '
        body=str(sum(want in l for l in open(D+'/hits.log'))).encode()
    say(p); w.write(b'HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: %d\r\n\r\n'%len(body)+body); await w.drain(); w.close()
async def main():
    a=await asyncio.start_server(vpn,'127.0.0.1',21195); b=await asyncio.start_server(ctl,'127.0.0.1',21196)
    await asyncio.gather(a.serve_forever(),b.serve_forever())
asyncio.run(main())
