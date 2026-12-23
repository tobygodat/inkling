"""Compare every Mozilla page with the live Rust oracle. Exit nonzero on any difference."""
import collections, html, json, re, subprocess, sys
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

HERE = Path(__file__).resolve().parent
TARGET = HERE / "target"
PIN = "ab4027a8b37669745016869a37a504727992b2ba"
REPO = TARGET / "mozilla"
FIELDS = "title byline site published excerpt body leads icons".split()

def fetch():
    if not REPO.exists():
        subprocess.run(["git", "init", "-q", REPO], check=True)
        subprocess.run(["git","fetch","-q","--depth=1","https://github.com/mozilla/readability.git",PIN],cwd=REPO,check=True)
        subprocess.run(["git","checkout","-q",PIN],cwd=REPO,check=True)
    if subprocess.check_output(["git","rev-parse","HEAD"],cwd=REPO,text=True).strip()!=PIN:
        raise RuntimeError("unexpected revision")
    subprocess.run(["git","diff","--exit-code","HEAD","--","test/test-pages"],cwd=REPO,check=True)

def run(exe,row):
    return json.loads(subprocess.run([TARGET/exe],input=(json.dumps(row,ensure_ascii=False)+"\n").encode(),stdout=subprocess.PIPE,check=True,timeout=60).stdout)

def words(s):
    return collections.Counter(html.unescape(re.sub(r"<[^>]+>"," ",s)).split())

def compare(page):
    name=page.parent.name
    s=page.read_text(errors="replace")
    ref=run("debug/oracle",s)
    got=run("reader",["rust","",s])
    (TARGET/"results"/(name+".json")).write_text(json.dumps([ref,got],ensure_ascii=False))
    result={"name":name,"tree":bool(got and ref[0]==got[0])}
    if not got or not got[1] or not ref[1]:
        return result
    for k,x,y in zip(FIELDS,ref[1],got[1]):
        result[k]=x==y
    a,b=words(ref[1][5]),words(got[1][5])
    result["lost"]=sum((a-b).values())/max(1,sum(a.values()))
    result["extra"]=sum((b-a).values())/max(1,sum(a.values()))
    return result

if __name__=="__main__":
    fetch()
    (TARGET/"results").mkdir(exist_ok=True)
    pages=sorted(REPO.glob("test/test-pages/*/source.html"))
    if len(pages)!=130:raise RuntimeError(len(pages))
    with ThreadPoolExecutor(4) as pool:
        rows=list(pool.map(compare,pages))
    (TARGET/"mozilla.json").write_text(json.dumps(rows,indent=2))
    print({k:sum(r.get(k,False) for r in rows) for k in ["tree"]+FIELDS})
    print("within 1%",sum(max(r.get("lost",1),r.get("extra",1))<.01 for r in rows))
    print("losses >10%",[(r["name"],round(r.get("lost",1),2)) for r in rows if r.get("lost",1)>.1])
    sys.exit(any(not r.get(k) for r in rows for k in ["tree"]+FIELDS))
