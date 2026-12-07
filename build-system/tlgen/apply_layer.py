#!/usr/bin/env python3
"""Apply the difference between two TL schemas to the existing TelegramApi sources.

Usage: apply_layer.py <old.tl> <new.tl> <TelegramApi/Sources> <new_file_name>

Only types/functions whose generated code differs between the two schemas are touched, so any
iOS-specific additions in the existing sources (extra types/methods) are preserved.
Changed blocks are replaced in place; added ones go to <new_file_name>; the parser registry and
serializeObject switch in Api0.swift are updated accordingly.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import tlgen  # noqa: E402
import extract  # noqa: E402


def generate(path):
    types, functions = tlgen.parse_schema(path)
    types.pop('Bool', None)
    indirect = tlgen.indirect_types(types)
    tblocks = {r: tlgen.gen_type(r, c, r in indirect) for r, c in types.items()}
    fblocks = {f.name: tlgen.gen_function(f) for f in functions}
    return types, functions, tblocks, fblocks


def main():
    old_tl, new_tl, src, new_file = sys.argv[1:5]
    _, _, old_t, old_f = generate(old_tl)
    new_types, new_functions, new_t, new_f = generate(new_tl)
    existing = extract.extract(src)

    changed_t = sorted(k for k in set(old_t) & set(new_t) if old_t[k] != new_t[k])
    added_t = sorted(set(new_t) - set(old_t))
    removed_t = sorted(set(old_t) - set(new_t))
    changed_f = sorted(k for k in set(old_f) & set(new_f) if old_f[k] != new_f[k])
    added_f = sorted(set(new_f) - set(old_f))
    removed_f = sorted(set(old_f) - set(new_f))

    # Replace / remove blocks in place.
    file_edits = {}
    for kind, keys, new_blocks, remove in (('types', changed_t, new_t, False), ('types', removed_t, None, True),
                                           ('functions', changed_f, new_f, False), ('functions', removed_f, None, True)):
        for k in keys:
            if k not in existing[kind]:
                if not remove:
                    # Not present in iOS sources yet: treat as added.
                    (added_t if kind == 'types' else added_f).append(k)
                continue
            entry = existing[kind][k]
            file_edits.setdefault(entry['file'], []).append((entry['code'], '' if remove else new_blocks[k]))
    for fname, edits in file_edits.items():
        path = os.path.join(src, fname)
        text = open(path).read()
        for old_code, new_code in edits:
            assert text.count(old_code) == 1, (fname, old_code[:80])
            if new_code:
                text = text.replace(old_code, new_code)
            else:
                text = text.replace(old_code + '\n', '')
        open(path, 'w').write(text)

    if added_t or added_f:
        parts = [new_t[k] for k in sorted(added_t)] + [new_f[k] for k in sorted(added_f)]
        open(os.path.join(src, new_file), 'w').write('\n'.join(parts) + '\n')

    # Api0.swift: namespaces, parser registry, serializeObject.
    api0_path = os.path.join(src, 'Api0.swift')
    api0 = open(api0_path).read()

    top_ns = sorted({k.split('.')[0] for k in new_t if '.' in k})
    ns_block_m = re.search(r'public enum Api \{\n((?:    public enum \w+ \{\}\n)+)', api0)
    declared = re.findall(r'    public enum (\w+) \{\}', ns_block_m.group(1))
    wanted = sorted(set(declared) | set(top_ns))
    api0 = api0.replace(ns_block_m.group(1), ''.join('    public enum %s {}\n' % n for n in wanted), 1)

    fn_ns = sorted({f.name.split('.')[0] for f in new_functions if '.' in f.name})
    fn_block_m = re.search(r'    public enum functions \{\n((?:        public enum \w+ \{\}\n)+)', api0)
    fn_declared = re.findall(r'        public enum (\w+) \{\}', fn_block_m.group(1))
    fn_wanted = sorted(set(fn_declared) | set(fn_ns))
    api0 = api0.replace(fn_block_m.group(1), ''.join('        public enum %s {}\n' % n for n in fn_wanted), 1)

    touched_types = set(changed_t) | set(added_t) | set(removed_t)
    reg_lines = api0.split('\n')
    kept = []
    for line in reg_lines:
        m = re.match(r'    dict\[-?\d+\] = \{ return (Api\.[\w.]+)\.parse_\w+\(\$0\) \}$', line)
        if m:
            tl = m.group(1)[len('Api.'):]
            if tl in touched_types:
                continue
        kept.append(line)
    api0 = '\n'.join(kept)
    new_reg = []
    for t in sorted(touched_types - set(removed_t)):
        for c in sorted(new_types[t], key=lambda c: c.short):
            new_reg.append('    dict[%d] = { return %s.parse_%s($0) }' % (c.id, tlgen.swift_type_name(t), c.short))
    api0 = api0.replace('    return dict\n}()', '\n'.join(new_reg) + '\n    return dict\n}()', 1)

    for t in sorted(added_t):
        case = '        case let _1 as %s:\n            _1.serialize(buffer, boxed)\n' % tlgen.swift_type_name(t)
        api0 = api0.replace('        default:\n            break\n        }\n    }\n}', case + '        default:\n            break\n        }\n    }\n}', 1)
    for t in sorted(removed_t):
        case = '        case let _1 as %s:\n            _1.serialize(buffer, boxed)\n' % tlgen.swift_type_name(t)
        api0 = api0.replace(case, '', 1)
    open(api0_path, 'w').write(api0)

    print('types changed', changed_t)
    print('types added', added_t)
    print('types removed', removed_t)
    print('functions changed', changed_f)
    print('functions added', added_f)
    print('functions removed', removed_f)


if __name__ == '__main__':
    main()
