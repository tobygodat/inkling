"""Compare the exact system corpus from system.list. Run from compare/pdf."""
from concurrent.futures import ThreadPoolExecutor
from collections import Counter
from pathlib import Path
import hashlib
import json
import re
import subprocess
import time

import pikepdf
from compare import run

ROOT = Path('tmp/system')
REFERENCE = Path('tmp/target/debug/pdf-reference').resolve()
WORKERS = 4
TITLES = {12,195,212,220,228,249,251,257,258,263,266,267,274,296,307,308,
          309,315,329,333,335,337,339,342,344}
LOGOS = {301:5, 318:4}


def expand_widths(source, destination):
    """Replace each CID range with its equivalent explicit width array."""
    count = 0
    with pikepdf.open(source) as doc:
        for font in doc.objects:
            if not isinstance(font,pikepdf.Dictionary) or font.get('/Subtype') not in (
                    pikepdf.Name.CIDFontType0, pikepdf.Name.CIDFontType2) or '/W' not in font:
                continue
            items = iter(font.W)
            widths = pikepdf.Array()
            for first in items:
                value = next(items)
                if not isinstance(value,pikepdf.Array):
                    assert first <= value <= 65535
                    value = pikepdf.Array([next(items)] * (value-first+1))
                    count += 1
                widths.extend([first,value])
            font.W = widths
        assert count == 15
        doc.save(destination)


def check_symbol_aliases(source, bars, comparisons):
    # Normalize just the BaseFont aliases, then ask Poppler which glyphs it sees.
    normalized = source.with_suffix('.symbol.pdf')
    with pikepdf.open(source) as doc:
        for obj in doc.objects:
            if isinstance(obj,pikepdf.Dictionary) and str(obj.get('/BaseFont')).startswith('/Symbol~'):
                obj.BaseFont = pikepdf.Name.Symbol
        doc.save(normalized)
    text = subprocess.check_output(['pdftotext','-raw',normalized,'-'],timeout=10).decode()
    assert text.count('\uf8f4') == bars and text.count('≥') == comparisons


def reference(group):
    # Each worker has a private cwd for the Rust builder's test-1.pdf side effect.
    cwd = group[0].parent
    subprocess.run([REFERENCE, *(p.name for p in group)], cwd=cwd, check=True, timeout=120)


def expected(i, path, ref, actual):
    if ref == actual:
        return 'identical'
    if i in TITLES:
        assert ref['title'] is None and actual['title']
        assert dict(ref,title=actual['title']) == actual
        return 'indirect title'
    if i == 351:
        expanded = path.with_name('expanded.pdf')
        assert run(expanded.read_bytes()) == actual == json.loads(expanded.with_suffix('.pdf.json').read_text())
        a,b = [[p for s in x['sections'] for p in s['paragraphs']] for x in (ref,actual)]
        assert (len(a),len(b)) == (594,592)
        assert len(' '.join(b))-len(' '.join(a)) == 53
        assert ''.join(a).replace(' ','') == ''.join(b).replace(' ','')
        return 'CID widths'
    if i in LOGOS or i in (3,4):
        changes = Counter()
        for section, other in zip(ref['sections'],actual['sections']):
            for j,(a,b) in enumerate(zip(section['paragraphs'],other['paragraphs'])):
                if i in LOGOS:
                    changes['logo'] += b.count('\uf8ff')
                    assert b.replace('\uf8ff','!') == a
                else:
                    for c in ('ï','\uf8f4','³'):
                        changes[c] += a.count(c)
                    assert a.replace('ï','|').replace('\uf8f4','|').replace('³','≥').replace('|| ,and','||,and') == b
                section['paragraphs'][j] = b
        assert ref == actual
        if i in LOGOS:
            assert changes['logo'] == LOGOS[i]
            return 'Apple logo'
        assert (changes['ï'],changes['\uf8f4'],changes['³']) == ((16,2,2) if i == 3 else (2,5,0))
        return 'Symbol'
    raise AssertionError(f'unexpected difference in {i}')


def main():
    start = time.monotonic()
    seen = set()
    files = []
    groups = [[] for _ in range(WORKERS)]
    for i, name in enumerate(Path('system.list').read_text().splitlines()):
        data = Path(name).read_bytes()
        seen.add(hashlib.sha256(data).digest())
        worker = i % WORKERS
        path = ROOT / str(worker) / f'{i}.pdf'
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(data)
        groups[worker].append(path)
        files.append(path)
    assert len(files) == len(seen) == 605
    check_symbol_aliases(files[3],18,2)
    check_symbol_aliases(files[4],7,0)
    expanded = files[351].with_name('expanded.pdf')
    expand_widths(files[351],expanded)
    groups[351 % WORKERS].append(expanded)
    with ThreadPoolExecutor(WORKERS) as pool:
        jobs = [pool.submit(reference,g) for g in groups]
        outputs = [run(p.read_bytes()) for p in files]
        for job in jobs:
            job.result()
    counts = Counter()
    for i,(path,actual) in enumerate(zip(files,outputs)):
        ref = json.loads(path.with_suffix('.pdf.json').read_text())
        try:
            if isinstance(actual,dict):
                for section in actual['sections']:
                    for text in section['paragraphs']:
                        assert not re.search(r'[\x00-\x1f\x7f-\x9f]',text)
            counts[expected(i,path,ref,actual)] += 1
        except AssertionError:
            print('failed',i,Path('system.list').read_text().splitlines()[i])
            raise
    print(counts,round(time.monotonic()-start,2),'seconds')
    assert counts == Counter({'identical':575,'indirect title':25,'Apple logo':2,'Symbol':2,'CID widths':1})


if __name__ == '__main__':
    main()
