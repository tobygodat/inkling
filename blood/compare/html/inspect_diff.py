import json
for line in open('target/rust.jsonl'):
 g,n,s,t,v,a,b=json.loads(line)
 if g=='random':continue
 print(n,end=' ')
 if not a or not b: print(bool(a),bool(b));continue
 for j,(x,y) in enumerate(zip(a,b)):
  if x!=y:
   i=next((i for i,(a1,b1) in enumerate(zip(x,y)) if a1!=b1),min(len(x),len(y)))
   print(j,i,repr(x[max(i-12,0):i+32]),repr(y[max(i-12,0):i+32]),end=' ')
 print()
