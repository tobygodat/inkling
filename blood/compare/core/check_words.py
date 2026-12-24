from pathlib import Path
import subprocess,json,sys
cases=[]
for line in Path(__file__).with_name('WordBreakTest.txt').read_text().splitlines():
    row=line.split('#')[0].strip()
    if row:
        cases.append([''.join(chr(int(c,16)) for c in part.replace('×',' ').split()) for part in row.split('÷')[1:-1]])
raw=''.join(json.dumps([''.join(case)])+'\n' for case in cases)
out=subprocess.check_output(sys.argv[1:],input=raw.encode()).decode().split('\n')
assert len(out)==len(cases)+1,len(out)
bad=[(case,json.loads(actual)) for case,actual in zip(cases,out) if case!=json.loads(actual)]
print(len(cases),'word break cases,',len(bad),'mismatches',ascii(bad[:8]))
assert not bad
