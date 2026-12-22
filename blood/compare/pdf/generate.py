from pathlib import Path
from reportlab.pdfgen.canvas import Canvas
import pikepdf as pdf
import subprocess,base64,random
tmp=Path('tmp')
samples=['Français Noël déjà vu — quoi ?','Привет мир как дела сегодня','中文文档测试汉字阅读','日本語の文章です。','한국어 문서입니다','Γειά σου κόσμε','שלום עולם','العربية مرحبا','हिन्दी नमस्ते','café ﬁ ﬂ € æ ø ß','This is an ordinary page of English prose.','😀 🐈 🌲 🐦']
for i,s in enumerate(samples):
 src=tmp/'input.txt'
 src.write_text((s+' ')*8+'\n\n'+s+'\n')
 with (tmp/f'cups{i}.pdf').open('wb') as out:
    subprocess.run(['cupsfilter',src],stdout=out,stderr=subprocess.DEVNULL,check=True)
for i,font in enumerate(['Times-Roman','Helvetica','Courier','Times-Italic','Helvetica-Bold','Courier-Oblique']):
 c=Canvas(str(tmp/f'canvas{i}.pdf'),pageCompression=i%2,invariant=True)
 c.setTitle('Generated   title '+str(i)); c.setAuthor('Test Writer')
 for j in range([1,2,3,5,11,22][i]):
    if i==5 and j in [1,8,12]:
        c.bookmarkPage(str(j)); c.addOutlineEntry('Chapter '+str(j),str(j))
    c.setFont(font,11)
    c.drawString(60,780,'Running title, issue '+str(j))
    c.drawString(50,740,'This is the '+chr(65+j)+' example of a long paragraph on this particular page.')
    c.drawString(50,726,'The words continue on a new line with a hyph-')
    c.drawString(50,712,'enated word and stop here.')
    c.drawString(50,670,'A new paragraph, beginning with '+chr(65+j)+' and ending in punctuation!')
    c.drawString(280,30,'Page '+str(j+1)); c.showPage()
 c.save()
with pdf.open(tmp/'canvas0.pdf') as doc:
 for r in range(2,7):
    doc.save(tmp/f'encrypted{r}.pdf',encryption=pdf.Encryption(owner='sample',user='',R=r,aes=r>=4,metadata=r>=4))
 doc.save(tmp/'locked.pdf',encryption=pdf.Encryption(owner='sample',user='required'))
 doc.save(tmp/'objectstreams.pdf',object_stream_mode=pdf.ObjectStreamMode.generate)
 data=doc.pages[0].Contents.read_bytes()
 def lzw(b):
    # Clear before each 200-byte group so codes remain nine bits.
    bits=''.join('100000000'+''.join(f'{v:09b}' for v in b[i:i+200]) for i in range(0,len(b),200))+'100000001'
    return int(bits.ljust((len(bits)+7)//8*8,'0'),2).to_bytes((len(bits)+7)//8,'big')
 for name,raw in [('LZW',lzw(data)),('ASCII85',base64.a85encode(data)+b'~>'),('ASCIIHex',data.hex().encode()+b'>'),('RunLength',b''.join(bytes([len(data[i:i+128])-1])+data[i:i+128] for i in range(0,len(data),128))+b'\x80')]:
    doc.pages[0].Contents.write(raw,filter=pdf.Name('/'+name+'Decode'))
    doc.save(tmp/f'{name}.pdf',compress_streams=False,stream_decode_level=pdf.StreamDecodeLevel.none)
 rng=random.Random(2616)
 for i in range(20):
    stream=b'BT /F1 12 Tf 50 760 Td 15 TL\n'
    for j in range(8):
        stream+=b'[(A line with) '+str(rng.randrange(-300,300)).encode()+b' (some kerning) ( and more words.)] TJ T*\n'
    doc.pages[0].Contents.write(stream+b'ET')
    doc.save(tmp/f'random{i}.pdf')
b=(tmp/'canvas0.pdf').read_bytes()
(tmp/'damaged.pdf').write_bytes(b.split(b'startxref')[0]+b'startxref\n1\n%%EOF\n')
