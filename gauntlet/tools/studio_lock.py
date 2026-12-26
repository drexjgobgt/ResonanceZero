# One Studio, many agents. usage: py -3 studio_lock.py acquire <who> [maxWaitSeconds=540] | release <who> | status
import os, sys, time, json
P = r'D:\Resonanze Zero\gauntlet\.studio_lock'; Q = P + '_queue'; STALE = 900
cmd = sys.argv[1]; who = sys.argv[2] if len(sys.argv) > 2 else ''
def cur():
    try: return json.load(open(P))
    except Exception: return None
if cmd == 'status': print(cur(), sorted(os.listdir(Q)) if os.path.isdir(Q) else []); sys.exit()
if cmd == 'release':
    c = cur()
    if c and c['who'] == who: os.remove(P); print('released')
    else: print('not yours:', c)
    sys.exit()
os.makedirs(Q, exist_ok=True); wait = float(sys.argv[3]) if len(sys.argv) > 3 else 540
tk = [f for f in os.listdir(Q) if f.endswith('~' + who)]
tk = tk[0] if tk else '%d~%s' % (time.time() * 1000, who)
end = time.time() + wait
while time.time() < end:
    open(os.path.join(Q, tk), 'w').close()
    c = cur()
    if c and time.time() - c['t'] > STALE: os.remove(P); c = None
    live = sorted(f for f in os.listdir(Q) if time.time() - os.path.getmtime(os.path.join(Q, f)) < 700)
    if (c is None or c['who'] == who) and live and live[0] == tk:
        try:
            if c: os.remove(P)
            fd = os.open(P, os.O_CREAT | os.O_EXCL | os.O_WRONLY); os.write(fd, json.dumps({'who': who, 't': time.time()}).encode()); os.close(fd)
            os.remove(os.path.join(Q, tk)); print('ACQUIRED (15 min max; release as soon as you can)'); sys.exit()
        except FileExistsError: pass
    time.sleep(2)
print('TIMEOUT: still queued as', tk, '- run the same command again to keep your place'); sys.exit(1)
