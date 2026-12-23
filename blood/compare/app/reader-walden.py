import re, sys, zipfile
from pathlib import Path
path = Path("books/examples/walden.rs")
source = path.read_text()
strings = {key: text.encode() for key, _, text in re.findall(r'const (\w+): &str = r(#+)"(.*?)"\2;', source, re.S)}
with zipfile.ZipFile(sys.argv[1], "w") as book:
    for name, value in re.findall(r'put\("([^"]+)", (.+)\);', source):
        if value.startswith('br#"'):
            data = value[4:-2].encode()
        elif value.startswith('b"'):
            data = value[2:-1].encode()
        elif value.startswith('include_bytes!'):
            data = (path.parent / value.split('"')[1]).read_bytes()
        else:
            data = strings[value.split('.')[0]]
        book.writestr(name, data)
    assert len(book.namelist()) == 8
