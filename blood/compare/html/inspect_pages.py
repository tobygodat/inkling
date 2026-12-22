import json,sys
from pathlib import Path
for p in sorted(Path('target/results').glob('*.json')):
 if len(sys.argv)>2 and p.stem not in sys.argv[2:]:continue
 a,b=json.loads(p.read_text())
 k=sys.argv[1]
 if not b or not b[1]:print(p.stem,'missing');continue
 x,y=(a[0],b[0]) if k=='tree' else (a[1][int(k)],b[1][int(k)])
 if x!=y:
  i=next((i for i,(j,l) in enumerate(zip(x,y)) if j!=l),min(len(x),len(y)))
  print(p.stem,repr(x[max(0,i-9):i+25]),repr(y[i:i+25]))
