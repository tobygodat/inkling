import json, re, subprocess, random, sys, os, zipfile
from pathlib import Path
os.chdir(Path(__file__).parent)
def run(cmd, rows):
    data=''.join(json.dumps(row,ensure_ascii=False)+'\n' for row in rows)
    p=subprocess.run([cmd],input=data.encode(),stdout=subprocess.PIPE,check=True)
    out=p.stdout.split(b'\n')[:-1]
    if len(out)!=len(rows):
        print('driver failure',cmd,len(out),repr(rows[len(out)])[:250])
        raise RuntimeError
    return [json.loads(x) for x in out]
def attr_name(ns,key):
    if ns and key=='xmlns':return 'xmlns xmlns'
    if ns and key in ('xlink:actuate','xlink:arcrole','xlink:href','xlink:role','xlink:show',
                      'xlink:title','xlink:type','xml:lang','xml:space','xmlns:xlink'):
        return key.replace(':',' ')
    return key

def tree(rows):
    lines=[]
    last=None
    for tag,data,ns,d,closed,*attrs in rows:
        pre='| '+'  '*int(d)
        if tag=='#text':
            if last==(tag,d):lines[-1]=lines[-1][:-1]+data+'"'
            elif data:lines.append(pre+'"'+data+'"')
        elif tag=='#comment':lines.append(pre+'<!-- '+data+' -->')
        elif tag=='#doctype':
            ids=dict(zip(attrs[::2],attrs[1::2]))
            suffix=' "'+ids.get('public','')+'" "'+ids.get('system','')+'"' if ids else ''
            lines.append(pre+'<!DOCTYPE '+data+suffix+'>')
        else:
            lines.append(pre+'<'+(ns+' ' if ns else '')+tag+'>')
            for k,v in sorted((attr_name(ns,k),v) for k,v in zip(attrs[::2],attrs[1::2])):
                lines.append(pre+'  '+k+'="'+v+'"')
        if tag=="template" and not ns:lines.append(pre+"  content")
        last=tag,d
    return '\n'.join(lines)
def tokens(rows):
    out=[]
    for t,v,ns,d,c,*attrs in rows:
        if t=='#text':
            if out and out[-1][0]=='Character':out[-1][1]+=v
            elif v:out.append(['Character',v])
        elif t=='#comment':out.append(['Comment',v])
        elif t=='#doctype':
            ids=dict(zip(attrs[::2],attrs[1::2]))
            out.append(['DOCTYPE',v or None,ids.get('public'),ids.get('system'),c=='0'])
        elif t.startswith('/'):out.append(['EndTag',t[1:]])
        else:out.append(['StartTag',t,dict(zip(attrs[::2],attrs[1::2]))]+([True] if c=='1' else []))
    return out
def suites():
    remaining=[]
    for kind,files in [('tokens',sorted(Path('tests/tokenizer').glob('*.test'))),('tree',sorted(Path('tests/tree-construction').rglob('*.dat')))]:
        if not files:raise RuntimeError("missing html5lib tests")
        total=passed=0
        for f in files:
            cases=[]
            if kind=='tokens':
                for a in next(iter(json.loads(f.read_text()).values())):
                    for state in a.get('initialStates',['Data state']):
                        raw='' if state=='Data state' else a.get('lastStartTag','plaintext' if state=='PLAINTEXT state' else 'textarea' if state=='RCDATA state' else 'script')
                        if state=='CDATA section state':raw='#cdata'
                        if state=='RCDATA state':raw='#rc:'+raw
                        s=a['input']; expected=a['output']
                        if a.get('doubleEscaped'):
                            s=re.sub(r'\\u([0-9a-fA-F]{4})',lambda m:chr(int(m[1],16)),s)
                            expected=json.loads(json.dumps(expected).replace('\\\\u','\\u'))
                        reason='surrogate' if any(0xd800<=ord(c)<=0xdfff for c in s) else ''
                        cases.append((raw,s,expected,reason))
            else:
                for a in re.split(r'^#data\n',f.read_bytes().decode(),flags=re.M)[1:]:
                    s=a.partition('#errors')[0].removesuffix('\n')
                    expected=a.split('\n#document\n')[-1].rstrip('\n')
                    context=a.split('#document-fragment\n')[1].split('\n')[0] if '#document-fragment\n' in a else ''
                    reason='scripted' if 'scripted' in f.parts else ''
                    cases.append((context,s,expected,reason))
            actual=iter(run('target/reader',[[kind,r,s] for r,s,e,x in cases if not x]))
            ok=0; skipped=0
            for raw,s,e,x in cases:
                if x: skipped+=1; v=x
                else:v=(tokens if kind=='tokens' else tree)(next(actual))
                if v==e:ok+=1
                else:
                    diff.write(json.dumps([str(f),raw,s,e,v])+'\n')
                    if kind=='tree' and not raw and not x:remaining.append(s)
            print(str(f.relative_to("tests")),ok,len(cases),skipped,flush=True)
            total+=len(cases);passed+=ok
        print(kind,passed,total)
    # Check ordinary document differences against the production parser as well.
    oracle=run('target/debug/oracle',remaining)
    actual=run('target/reader',[['rust','',s] for s in remaining])
    matched=sum(x[0]==y[0] for x,y in zip(oracle,actual))
    print('nonmatching documents identical to Rust',matched,len(remaining))
    if matched!=len(remaining):sys.exit(1)

def fixtures():
    rng=random.Random(int(os.environ.get('SEED',12345)))
    tags='div a p li ul table tr th td b i em section main br img span h2 article'.split()
    for i in range(500):
        yield 'random',str(i),''.join(rng.choice(['<'+t+'>','</'+t+'>','a &amp; b ']) for t in rng.choices(tags,k=rng.randrange(2,30)))
    for f in sorted(Path('../../../apple/Demo').glob('*.html')):yield 'demo',f.name,f.read_text()
    for f in sorted(Path('../../../books/src').rglob('*.rs')):
        for i,m in enumerate(re.finditer(r'"(<html>[^"\\]*</html>)"',f.read_text())):
            yield 'source',f.name+'-literal'+str(i),m[1]
        for i,m in enumerate(re.finditer(r'r(#*)"(.*?)"\1',f.read_text(),re.S)):
            s=m[2]
            if re.search(r'<(?:html|head|body|p|article|div|a|span|h1|section|aside|table|img)\b',s,re.I):
                for var,value,count in reversed(re.findall(r'let (words|body|comment) = "([^"]+)"\.repeat\((\d+)\)',f.read_text()[:m.start()])):
                    s=s.replace('{'+var+'}',value*int(count))
                yield 'source',f.name+str(i),s.replace('{{','{').replace('}}','}')
    for archive in ['pride-and-prejudice.epub','walden.epub']:
        if not (Path(sys.argv[2])/archive).is_file():raise FileNotFoundError(archive)
    for f in sorted(Path(sys.argv[2]).glob('*.epub')):
        with zipfile.ZipFile(f) as z:
            for name in z.namelist():
                if name.endswith(('.html','.xhtml','.htm')):yield f.name,name,z.read(name).decode('utf8')
def rust():
    import itertools
    failures=0
    for group,items in itertools.groupby(fixtures(),lambda a:a[0]):
        items=list(items)
        ref=run('target/debug/oracle',[s for g,n,s in items])
        got=run('target/reader',[['rust','',s] for g,n,s in items])
        counts=[0]*4
        for (g,n,s),(tree,art),v in zip(items,ref,got):
            if isinstance(v,str):v=[v,None]
            t,b=v or [None,None]
            checks=[tree==t,art==b,(art and art[:5])==(b and b[:5]),(art and art[5])==(b and b[5])]
            counts=[x+y for x,y in zip(counts,checks)]
            if not all(checks):diff.write(json.dumps([g,n,s,tree,t,art,b])+'\n')
        print(group,len(items),counts,flush=True)
        failures+=len(items)-min(counts)
    if failures:sys.exit(1)
with open('target/'+sys.argv[1]+'.jsonl','w') as diff:
    (suites if sys.argv[1]=='suites' else rust)()
