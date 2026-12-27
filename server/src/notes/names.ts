// What a folder or note may be called.

export const bytesOf = (text: string) => new TextEncoder().encode(text).byteLength;

/** The name as a disk that ignores case and accents' encoding compares it. */
export const keyOf = (name: string) => name.normalize("NFD").toUpperCase().toLowerCase().normalize("NFC");

export const nameFits = (name: string, folder: boolean) =>
  name.length > 0 &&
  bytesOf(name) <= 255 &&
  !name.startsWith(".") &&
  !/[/\0]/u.test(name) &&
  (folder || /.\.md$/iu.test(name));

const cut = (text: string, bytes: number) => {
  let out = "";
  let size = 0;

  for (const c of text) {
    size += bytesOf(c);

    if (size > bytes) break;
    out += c;
  }

  return out;
};

/** A file name for a draft of the older apps, which only had a title: its first line with words. */
export function nameFor(text: string): string {
  const line = text.slice(0, 4096).split(/\r?\n/u).find((l) => l.trim()) ?? "";

  const plain = line
    .trim()
    .replace(/^#+/u, "")
    .replaceAll(/[/\\:\p{Cc}]/gu, " ")
    .replaceAll(/\s+/gu, " ")
    .trim()
    .replace(/^\.+/u, "")
    .trim();

  return `${cut(plain, 80).trim() || "Untitled"}.md`;
}

/** `name` with a number: "Essay 2.md". */
export function numbered(name: string, folder: boolean, n: number): string {
  const end = folder ? "" : name.slice(-3);
  const stem = folder ? name : name.slice(0, -3);

  return `${cut(stem, 240)} ${n}${end}`;
}
