"""Papers and generated files that reach the reader's limits. Each is read in its own process, to measure its time and peak memory."""
import difflib,json,mmap,random,resource,subprocess,sys,time,urllib.request,zlib
import ctypes as c
from pathlib import Path
tmp=Path('tmp/limits')
# The words that may differ from the original, which reads the text of some figures with the wrong font.
papers={'1605.08803':40,'1609.02907':140,'1807.06209':180,'2005.14165':0,'2203.15556':0}
helvetica=b'<</Font<</L<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>%b>>/XObject<<%b>>>>'
sentence='the quick brown fox jumps over the lazy dog near the river bank.'

def child(path):
    parse=c.CDLL('tmp/pdf.dylib').ink_pdf_compare
    parse.argtypes=[c.c_char_p,c.c_size_t,c.c_void_p,c.c_size_t]
    parse.restype=c.c_uint64
    b=path.read_bytes()
    room=mmap.mmap(-1,1<<28)
    start=time.time()
    n=parse(b,len(b),(c.c_char*len(room)).from_buffer(room),len(room))
    seconds=time.time()-start
    peak=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/(1<<20 if sys.platform=='darwin' else 1024)
    print(json.dumps([seconds,peak,json.loads(room[:n])]))
def run(path):
    r=subprocess.run([sys.executable,__file__,path],capture_output=True,text=True,timeout=300)
    assert r.returncode==0,(path.name,r.returncode,r.stderr[-300:])
    seconds,peak,got=json.loads(r.stdout)
    print(f'{path.stem:12} {path.stat().st_size/(1<<20):6.1f} MB file {seconds:7.2f} s {peak:6.0f} MB peak',end=' ',flush=True)
    return words(got),peak
def words(parsed):
    return [parsed] if isinstance(parsed,str) else [w for s in parsed['sections'] for p in s['paragraphs'] for w in p.split()]

def stream(data,extra=b''):
    data=zlib.compress(data)
    return b'<<%b/Filter/FlateDecode/Length %d>>\nstream\n%b\nendstream'%(extra,len(data),data)
class Doc:
    def __init__(self,fonts=b'',forms=b''): self.objects=[b'<</Type/Catalog/Pages 2 0 R>>',b'',helvetica%(fonts,forms)]; self.pages=[]
    def add(self,o): self.objects.append(o); return len(self.objects)
    def page(self,data):
        n=data if isinstance(data,int) else self.add(stream(data))
        self.pages.append(self.add(b'<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Resources 3 0 R/Contents %d 0 R>>'%n))
        return n
    def save(self,name):
        self.objects[1]=b'<</Type/Pages/Count %d/Kids[%b]>>'%(len(self.pages),b' '.join(b'%d 0 R'%n for n in self.pages))
        at=[]
        with (tmp/f'{name}.pdf').open('wb') as f:
            f.write(b'%PDF-1.5\n')
            for i,o in enumerate(self.objects): at.append(f.tell()); f.write(b'%d 0 obj\n%b\nendobj\n'%(i+1,o))
            end=f.tell()
            f.write(b'xref\n0 %d\n0000000000 65535 f \n%b'%(len(at)+1,b''.join(b'%010d 00000 n \n'%n for n in at)))
            f.write(b'trailer\n<</Root 1 0 R/Size %d>>\nstartxref\n%d\n%%%%EOF\n'%(len(at)+1,end))
# Three sentences, unlike those of any other page, so that none is taken for a running title.
def text(n):
    names=[''.join(chr(97+(n*3+i)//26**k%26) for k in range(4)) for i in range(3)]
    return f"BT /L 10 Tf 50 750 Td {''.join(f'(On {name} {sentence}) Tj 0 -14 Td ' for name in names)}ET\n".encode()
def ranges(kind,n,row): return b'1 begincodespacerange <0000> <FFFF> endcodespacerange %d begin%b\n%bend%b'%(n,kind,b''.join(row(i) for i in range(n)),kind)

# Saves each file and gives its name with how many sentences must be read from it.
def generate():
    rng=random.Random(5)
    lines=b''.join(b'%.2f %.2f m %.2f %.2f l S\n'%tuple(rng.random()*600 for _ in range(4)) for _ in range(133000))
    d=Doc()
    for p in range(300): d.page(text(p*2)+lines[:1<<20]+b'\n'+text(p*2+1))
    d.save('long'); yield 'long',1800
    d=Doc()
    for p in range(70): d.page(text(p*2)+lines+text(p*2+1))
    d.save('drawings'); yield 'drawings',420
    d=Doc(b''.join(b'/F%d<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>'%i for i in range(8400)))
    for p in range(20): d.page(text(p)+b'BT 50 600 Td '+b''.join(b'/F%d 9 Tf (word ) Tj '%i for i in range(p*420,p*420+420))+b'ET')
    d.save('fonts'); yield 'fonts',60
    n=16000
    d=Doc(b'/C 4 0 R')
    d.add(b'<</Type/Font/Subtype/Type0/BaseFont/E/Encoding 6 0 R/ToUnicode 5 0 R/DescendantFonts[<</Type/Font/Subtype/CIDFontType0/W 7 0 R>>]>>')
    d.add(stream(ranges(b'bfrange',n,lambda i:b'<%04X> <%04X> <%04X>\n'%(i*4,i*4+1,0x4e00+i))))
    d.add(stream(b'/CMapName/E def '+ranges(b'cidrange',n,lambda i:b'<%04X> <%04X> %d\n'%(i*4,i*4+3,i*4)),b'/Type/CMap/CMapName/E'))
    d.add(b'['+b' '.join(b'%d %d 500'%(i*4,i*4+2) for i in range(n))+b']')
    for p in range(8): d.page(text(p)+b'BT /C 10 Tf 20 600 Td '+b''.join(b'<'+b''.join(b'%04X'%((p+i*37+j*911)%n*4) for j in range(40))+b'> Tj 0 -2 Td ' for i in range(300))+b'ET')
    d.save('ranges'); yield 'ranges',24
    d=Doc(forms=b'/X 4 0 R')
    for i in range(64): d.add(stream(b'/X Do' if i<63 else text(0),b'/Type/XObject/Subtype/Form/BBox[0 0 612 792]/Resources '+helvetica%(b'',b'/X %d 0 R'%(i+5))))
    d.page(b'/X Do'); d.save('nested'); yield 'nested',3
    d=Doc(forms=b'/X 4 0 R')
    for i in range(30): d.add(stream(b'/X Do '*10 if i<29 else b'0 0 m',b'/Type/XObject/Subtype/Form/BBox[0 0 612 792]/Resources '+helvetica%(b'',b'/X %d 0 R'%(i+5))))
    d.page(text(0)+text(1))
    for p in range(40): d.page(b'/X Do')
    d.save('tree'); yield 'tree',6
    for name,data in [('strings',b'('*(30<<20)),('empty',b'BT /L 1 Tf '+b'()Tj '*(6<<20))]:
        d=Doc(); d.page(text(0)+text(1)); n=d.page(data)
        for p in range(99): d.page(n)
        d.save(name); yield name,6
    d=Doc(); d.page(text(0)); d.page(b' '*(1<<30)); d.page(text(2)); d.save('bomb'); yield 'bomb',6

if __name__=='__main__':
    if sys.argv[1:]==['generate']: print(json.dumps(list(generate()))); sys.exit()
    if len(sys.argv)>1: child(Path(sys.argv[1])); sys.exit()
    tmp.mkdir(parents=True,exist_ok=True)
    for name in papers:
        with urllib.request.urlopen(f'https://arxiv.org/pdf/{name}') as r: (tmp/f'{name}.pdf').write_bytes(r.read())
    subprocess.run(['tmp/target/debug/pdf-reference',*[tmp/f'{name}.pdf' for name in papers]],check=True)
    failed=[]
    for name,allowed in papers.items():
        got,peak=run(tmp/f'{name}.pdf')
        want=words(json.loads((tmp/f'{name}.pdf.json').read_text()))
        changes=[o for o in difflib.SequenceMatcher(None,want,got,False).get_opcodes() if o[0]!='equal']
        less,more=sum(o[2]-o[1] for o in changes),sum(o[4]-o[3] for o in changes)
        print(f'{len(got)} words, {more} more and {less} fewer than Rust')
        if len(got)<1000 or less+more>allowed or peak>500: failed.append(name)
    # In a process of its own too: Linux counts the parent's peak as the child's.
    for name,sentences in json.loads(subprocess.check_output([sys.executable,__file__,'generate'])):
        got,peak=run(tmp/f'{name}.pdf')
        found=' '.join(got).count(sentence)
        print(f'{found} of {sentences} sentences')
        # Quartz unpacks the bomb before its length can be known.
        if found!=sentences or (peak>500 and name!='bomb'): failed.append(name)
    assert not failed,failed
