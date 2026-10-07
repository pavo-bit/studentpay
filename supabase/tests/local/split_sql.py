"""Split a .sql file into single-line statements for line-oriented
postgres --single execution. Handles -- comments, '...' literals (with ''
escapes) and $tag$...$tag$ dollar-quoted bodies."""
import re
import sys

TAG = re.compile(r"\$[A-Za-z_][A-Za-z0-9_]*\$|\$\$")


def split_sql(text):
    # Strip -- comments (not inside strings/dollar quotes).
    out_lines = []
    for line in text.split("\n"):
        buf = []
        i = 0
        in_str = False
        in_dollar = None
        while i < len(line):
            if in_dollar:
                if line.startswith(in_dollar, i):
                    buf.append(in_dollar)
                    i += len(in_dollar)
                    in_dollar = None
                else:
                    buf.append(line[i])
                    i += 1
                continue
            if in_str:
                if line.startswith("''", i):
                    buf.append("''")
                    i += 2
                elif line[i] == "'":
                    buf.append("'")
                    i += 1
                    in_str = False
                else:
                    buf.append(line[i])
                    i += 1
                continue
            if line.startswith("--", i):
                break
            if line[i] == "'":
                buf.append("'")
                i += 1
                in_str = True
                continue
            m = TAG.match(line, i)
            if m:
                in_dollar = m.group(0)
                buf.append(in_dollar)
                i += len(in_dollar)
                continue
            buf.append(line[i])
            i += 1
        out_lines.append(("".join(buf), in_str, in_dollar))
    # Join physical lines into logical statements: split on semicolons
    # outside strings/dollar quotes; one statement per output line.
    stmts = []
    cur = []
    in_str = False
    in_dollar = None
    for text_line, _, _ in out_lines:
        i = 0
        while i < len(text_line):
            if in_dollar:
                if text_line.startswith(in_dollar, i):
                    cur.append(in_dollar)
                    i += len(in_dollar)
                    in_dollar = None
                else:
                    cur.append(text_line[i])
                    i += 1
                continue
            if in_str:
                if text_line.startswith("''", i):
                    cur.append("''")
                    i += 2
                elif text_line[i] == "'":
                    cur.append("'")
                    i += 1
                    in_str = False
                else:
                    cur.append(text_line[i])
                    i += 1
                continue
            if text_line[i] == "'":
                cur.append("'")
                i += 1
                in_str = True
                continue
            m = TAG.match(text_line, i)
            if m:
                in_dollar = m.group(0)
                cur.append(in_dollar)
                i += len(in_dollar)
                continue
            if text_line[i] == ";":
                cur.append(";")
                stmt = "".join(cur).strip()
                if stmt.strip(";").strip():
                    stmts.append(" ".join("".join(cur).split()))
                cur = []
                i += 1
                continue
            cur.append(text_line[i])
            i += 1
        cur.append(" ")
    tail = "".join(cur).strip()
    if tail.strip(";").strip():
        stmts.append(" ".join(tail.split()))
    return stmts


if __name__ == "__main__":
    src = sys.argv[1]
    with open(src, encoding="utf-8") as f:
        text = f.read()
    for s in split_sql(text):
        print(s)
