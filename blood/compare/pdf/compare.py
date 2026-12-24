import ctypes as c,json,random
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
 matches=0
 differences=[]
 for p in sorted(Path('tmp').glob('*.pdf')):
    print(p,flush=True)
    actual=run(p.read_bytes())
    ref=json.loads(Path(str(p)+'.json').read_text())
    if actual==ref: matches+=1; continue
    differences.append(p.name)
    Path(str(p)+'.actual').write_text(json.dumps(actual,ensure_ascii=False,indent=2))
    a,b=[json.dumps(x,sort_keys=True,ensure_ascii=False) for x in (actual,ref)]
    i=next((i for i,(x,y) in enumerate(zip(a,b)) if x!=y),0)
    print('diff',len(a),len(b),i,a[max(0,i-40):i+100],b[max(0,i-40):i+100])

 print(f'{matches} exact matches, {len(differences)} differences', differences)
 expected=['ASCIIHex.pdf','RunLength.pdf','cid-HYSMyeongJo-Medium.pdf','cid-HeiseiMin-W3.pdf','cid-MSung-Light.pdf','cid-STSong-Light.pdf','damaged.pdf']
 assert differences==expected and matches==54
 baseline=json.loads(Path('tmp/canvas0.pdf.json').read_text())
 for name in ['ASCIIHex','RunLength','damaged']:
    assert run(Path(f'tmp/{name}.pdf').read_bytes())==baseline
 for font,text in [('HeiseiMin-W3','日本語の文章です'),('STSong-Light','简体中文的文章'),('HYSMyeongJo-Medium','한국어 문서입니다'),('MSung-Light','繁體中文的文章')]:
    assert run(Path(f'tmp/cid-{font}.pdf').read_bytes())['sections'][0]['paragraphs']==[' '.join([text]*8)]
