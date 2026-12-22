import ctypes as c,json,sys,random
from pathlib import Path
lib=c.CDLL('tmp/pdf.dylib')
parse=lib.ink_pdf_compare
parse.argtypes=[c.c_char_p,c.c_size_t,c.c_void_p,c.c_size_t]
parse.restype=c.c_uint64
out=c.create_string_buffer(8388608)
def run(b):
 n=parse(b,len(b),out,len(out))
 assert 0<n<=len(out),n
 return json.loads(out[:n])
if __name__=='__main__':
 for p in sorted(Path('tmp').glob('*.pdf')):
    print(p,flush=True)
    actual=run(p.read_bytes())
    ref=json.loads(Path(str(p)+'.json').read_text())
    if actual==ref: print('match'); continue
    Path(str(p)+'.actual').write_text(json.dumps(actual,ensure_ascii=False,indent=2))
    a,b=[json.dumps(x,sort_keys=True,ensure_ascii=False) for x in (actual,ref)]
    i=next((i for i,(x,y) in enumerate(zip(a,b)) if x!=y),0)
    print('diff',len(a),len(b),i,a[max(0,i-40):i+100],b[max(0,i-40):i+100])
