"""Seeded mutation test. Run in a child process with a per-input watchdog."""
from compare import run,Path,random
import signal,collections,hashlib
r=random.Random(2616)
files=[p.read_bytes() for p in sorted(Path('tmp').glob('*.pdf')) if p.stat().st_size<100000]
counts=collections.Counter()
seen=set()
while len(seen)<100000:
 original=r.choice(files)
 b=bytearray(original)
 for _ in range(1+r.randrange(6)):
    if not b: break
    j=r.randrange(len(b))
    k=r.randrange(8)
    if k==0: del b[j:j+1+r.randrange(80)]
    elif k==1: b[j:j]=r.randbytes(1+r.randrange(32))
    elif k==2: b[j:j+1]=r.choice([b'99999999',b'0 0 R',b'(',b'>>',b'\x00'])
    else: b[j]^=1<<r.randrange(8)
 digest=hashlib.sha256(b).digest()
 if digest in seen or b==original: continue
 seen.add(digest)
 i=len(seen)-1
 signal.alarm(3)
 a=run(bytes(b))
 signal.alarm(0)
 counts[a if isinstance(a,str) else 'readable']+=1
 if (i+1)%1000==0: print(i+1,counts,flush=True)
