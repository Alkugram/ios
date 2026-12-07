#!/usr/bin/env python3
"""Split existing TelegramApi Api*.swift files into per-type / per-function blocks.

Usage: extract.py <Sources dir> <out.json>
Output: {"types": {key: {"file": f, "code": c}}, "functions": {...}}
"""
import glob
import json
import os
import re
import sys

TYPE_HDR = re.compile(r'^public extension Api(?:\.(\w+))? \{$')
FUNC_HDR = re.compile(r'^public extension Api\.functions(?:\.(\w+))? \{$')


def extract(src):
    res = {'types': {}, 'functions': {}}
    files = sorted(glob.glob(os.path.join(src, 'Api*.swift')), key=lambda p: int(re.findall(r'\d+', os.path.basename(p))[0]))
    for path in files:
        name = os.path.basename(path)
        if name == 'Api0.swift':
            continue
        lines = open(path).read().split('\n')
        i = 0
        while i < len(lines):
            line = lines[i]
            fm = FUNC_HDR.match(line)
            tm = TYPE_HDR.match(line) if not fm else None
            if fm or tm:
                j = i + 1
                while j < len(lines) and lines[j] != '}':
                    j += 1
                block = '\n'.join(lines[i:j + 1])
                if fm:
                    ns = fm.group(1) or ''
                    m = re.search(r'^    static func (\w+)\(', block, re.M)
                    key = (ns + '.' if ns else '') + m.group(1)
                    res['functions'][key] = {'file': name, 'code': block}
                else:
                    ns = tm.group(1) or ''
                    m = re.search(r'^    (?:indirect )?enum (\w+):', block, re.M)
                    key = (ns + '.' if ns else '') + m.group(1)
                    res['types'][key] = {'file': name, 'code': block}
                i = j + 1
            else:
                i += 1
    return res


if __name__ == '__main__':
    json.dump(extract(sys.argv[1]), open(sys.argv[2], 'w'), ensure_ascii=False)
