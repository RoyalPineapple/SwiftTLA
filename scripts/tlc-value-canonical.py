#!/usr/bin/env python3
"""Prints a value that TLC printed in one canonical spelling, so two runs' prints compare as text.

usage: scripts/tlc-value-canonical.py [--names] < printed-value

With --names, the value must be <<label, record>> (or <<label, <<>>>>); it prints the record's field names, one a line.

TLC prints a set's members and a record's fields in its own internal order, which depends on the order it first met
each string. Two runs that load modules in another order print one value two ways. This sorts set members, record
fields and the pairs of a function written with `:>` and `@@`; a sequence keeps its order. Anything it can't read
fails, so an unreadable print never compares as equal.
"""
import re
import sys

TOKEN = re.compile(r'\s*(<<|>>|\|->|:>|@@|[{}\[\](),]|"(?:[^"\\]|\\.)*"|-?\d+|[A-Za-z_][\w]*)')


def tokens(text: str) -> list[str]:
    result, at = [], 0
    text = text.strip()
    while at < len(text):
        m = TOKEN.match(text, at)
        if not m:
            raise ValueError(f"unreadable at {text[at:at + 20]!r}")
        result.append(m.group(1))
        at = m.end()
    return result


def parse(toks: list[str], at: int) -> tuple[str, int]:
    """One value starting at toks[at], in canonical spelling, and the index after it."""
    tok = toks[at]
    if tok in ("<<", "{"):
        close = ">>" if tok == "<<" else "}"
        items, at = [], at + 1
        while toks[at] != close:
            item, at = parse(toks, at)
            items.append(item)
            if toks[at] == ",":
                at += 1
        if tok == "{":
            items = sorted(set(items))
        return tok + ", ".join(items) + close, at + 1
    if tok == "[":
        fields, at = [], at + 1
        while toks[at] != "]":
            name, at = toks[at], at + 1
            if toks[at] != "|->":
                raise ValueError("expected |->")
            value, at = parse(toks, at + 1)
            fields.append(f"{name} |-> {value}")
            if toks[at] == ",":
                at += 1
        return "[" + ", ".join(sorted(fields)) + "]", at + 1
    if tok == "(":
        pairs, at = [], at + 1
        while toks[at] != ")":
            key, at = parse(toks, at)
            if toks[at] != ":>":
                raise ValueError("expected :>")
            value, at = parse(toks, at + 1)
            pairs.append(f"{key} :> {value}")
            if toks[at] == "@@":
                at += 1
        return "(" + " @@ ".join(sorted(pairs)) + ")", at + 1
    if tok in (">>", "}", "]", ")", ",", "|->", ":>", "@@"):
        raise ValueError(f"unexpected {tok}")
    return tok, at + 1


def field_names(toks: list[str]) -> list[str]:
    """The field names of the record in <<label, record>>."""
    if toks[:3] != ["<<", toks[1], ","] or not toks[1].startswith('"'):
        raise ValueError("expected <<label, record>>")
    if toks[3:6] == ["<<", ">>", ">>"]:
        return []
    if toks[3] != "[":
        raise ValueError("expected a record")
    names, at = [], 4
    while toks[at] != "]":
        names.append(toks[at])
        if toks[at + 1] != "|->":
            raise ValueError("expected |->")
        _, at = parse(toks, at + 2)
        if toks[at] == ",":
            at += 1
    return names


def main() -> int:
    toks = tokens(sys.stdin.read())
    value, at = parse(toks, 0)
    if at != len(toks):
        raise ValueError("trailing text")
    if sys.argv[1:] == ["--names"]:
        print("\n".join(field_names(toks)))
    else:
        print(value)
    return 0


if __name__ == "__main__":
    sys.exit(main())
