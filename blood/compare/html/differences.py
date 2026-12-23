"""Index the first observable divergence of every failed comparison."""
from pathlib import Path
import json
import os
os.chdir(Path(__file__).parent)

def delta(x,y):
    if not isinstance(x,str):x=json.dumps(x,ensure_ascii=True)
    if not isinstance(y,str):y=json.dumps(y,ensure_ascii=True)
    i=next((i for i,(a,b) in enumerate(zip(x,y)) if a!=b),min(len(x),len(y)))
    return [str(i),json.dumps(x[i:i+34],ensure_ascii=True),json.dumps(y[i:i+34],ensure_ascii=True)]

print('case\tstage\tfirst differing character\texpected suffix\tactual suffix')
for index,line in enumerate(open('target/suites.jsonl'),1):
    f,state,source,expected,actual=json.loads(line)
    group=f.split('/')[-1]
    if isinstance(actual,str) and actual in ('surrogate','scripted'):stage=actual
    elif 'tokenizer/' in f:stage='XML compatibility'
    elif '<selectedcontent>' in source:stage='selectedcontent cloning'
    elif state:stage='context '+state
    elif '<template' in source:stage='template'
    elif '<noscript' in source:stage='scripting mode'
    elif '<svg' in source or '<math' in source:stage='foreign content'
    elif '<table' in source or '<td' in source:stage='table insertion'
    elif 'adoption' in group or '<b>' in source or '<i>' in source:stage='formatting'
    elif 'frameset' in source:stage='frameset'
    elif 'form' in source:stage='form'
    else:stage='tree recovery'
    print(str(index)+' '+group,stage,*delta(expected,actual),sep='\t')
for line in open('target/rust.jsonl'):
    group,n,s,t,v,a,b=json.loads(line)
    if t!=v:print(group+' '+n,'tree',*delta(t,v),sep='\t')
    if a!=b:
        if a is None or b is None:print(group+' '+n,'extraction',*delta(a,b),sep='\t')
        else:
            for label,x,y in zip(['title','byline','site','published','excerpt','article','leads','icons'],a,b):
                if x!=y:print(group+' '+n,label,*delta(x,y),sep='\t')
