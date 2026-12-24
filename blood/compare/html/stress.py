import os,random,subprocess,json
from pathlib import Path
rng=random.Random(int(os.environ.get('SEED',117)))
tags='p a table template html head body title script style textarea svg math frameset frame li b i tr td th div form input select button footer br pre ruby rt'.split()
parts=['<'+t+'>' for t in tags]+['</'+t+'>' for t in tags]+['\0','🎵','<','>','<!','<!--é-->',"'",'&é;','</','é','','<!doctype html>','¿','&','#','☂','\n','ééé']
for batch in range(100):
    inputs=[''.join(rng.choices(parts,k=rng.randrange(1,70))) for i in range(100)]
    rows=''.join(json.dumps(['rust','',s])+'\n' for s in inputs)
    p=subprocess.run([Path(__file__).parent/'target/reader'],input=rows.encode(),stdout=subprocess.PIPE,timeout=10)
    count=p.stdout.count(b'\n')
    if count!=len(inputs) or p.returncode:raise RuntimeError(batch,count,inputs[count:count+1])
print('10000 inputs completed')
