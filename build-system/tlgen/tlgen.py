#!/usr/bin/env python3
"""TL schema -> Swift generator reproducing the format of submodules/TelegramApi/Sources/Api*.swift.

Usage:
  tlgen.py blocks <api.tl> <out.json>     # emit {"types": {key: code}, "functions": {key: code}, "registry": [...]}

Keys: types are "<ns>.<Type>" (ns may be empty), functions "<ns>.<name>".
"""
import json
import re
import sys

SWIFT_KEYWORDS = {
    "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init", "inout",
    "internal", "let", "open", "operator", "private", "protocol", "public", "rethrows", "static", "struct",
    "subscript", "typealias", "var", "break", "case", "continue", "default", "defer", "do", "else", "fallthrough",
    "for", "guard", "if", "in", "repeat", "return", "switch", "where", "while", "as", "catch", "false", "is",
    "nil", "super", "self", "throw", "throws", "true", "try",
}

LINE_RE = re.compile(r'^([\w.]+)#([0-9a-f]+)\s*(.*?)\s*=\s*([\w.<>]+)\s*;$')


def to_int32(hex_str):
    v = int(hex_str, 16)
    if v >= 0x80000000:
        v -= 0x100000000
    return v


def camel(name):
    parts = name.split('_')
    out = parts[0] + ''.join(p[:1].upper() + p[1:] for p in parts[1:])
    return out


def field_name(name):
    n = camel(name)
    return '`%s`' % n if n in SWIFT_KEYWORDS else n


def bare_field(name):
    return camel(name)


def upper_first(s):
    return s[:1].upper() + s[1:]


class Param:
    def __init__(self, name, type_str):
        self.raw_name = name
        self.name = field_name(name)
        self.plain_name = bare_field(name)
        self.flag = None  # (flags_field_plain_name, bit)
        t = type_str
        m = re.match(r'^(\w+)\.(\d+)\?(.+)$', t)
        if m:
            self.flag = (camel(m.group(1)), int(m.group(2)))
            t = m.group(3)
        self.type = t

    @property
    def is_flags_field(self):
        return self.type == '#'

    @property
    def is_true_flag(self):
        return self.flag is not None and self.type == 'true'


class Combinator:
    def __init__(self, name, cid, params, result, is_function):
        self.name = name
        self.id = to_int32(cid)
        self.params = params
        self.result = result
        self.is_function = is_function
        if '.' in name:
            self.ns, self.short = name.split('.', 1)
        else:
            self.ns, self.short = '', name

    @property
    def fields(self):
        return [p for p in self.params if not p.is_true_flag]


def parse_schema(path):
    types = {}
    functions = []
    section = 'types'
    for raw in open(path):
        line = raw.strip()
        if not line or line.startswith('//'):
            continue
        if line == '---functions---':
            section = 'functions'
            continue
        if line == '---types---':
            section = 'types'
            continue
        m = LINE_RE.match(line)
        if not m:
            continue
        name, cid, params_str, result = m.groups()
        if name in ('vector', 'boolFalse', 'boolTrue', 'true', 'error', 'null') and section == 'types' and name in ('vector', 'true', 'error', 'null'):
            continue
        params = []
        for token in params_str.split():
            if token.startswith('{') or token == '?':
                continue
            if ':' not in token:
                continue
            pname, ptype = token.split(':', 1)
            params.append(Param(pname, ptype))
        c = Combinator(name, cid, params, result, section == 'functions')
        if section == 'functions':
            functions.append(c)
        else:
            types.setdefault(result, []).append(c)
    return types, functions


def swift_type_name(tl):
    if '.' in tl:
        ns, t = tl.split('.', 1)
        return 'Api.%s.%s' % (ns, t)
    return 'Api.%s' % tl


PRIM = {
    'int': 'Int32', 'long': 'Int64', 'double': 'Double', 'string': 'String', 'bytes': 'Buffer',
    'int256': 'Int256', '#': 'Int32',
}


def swift_type(t):
    m = re.match(r'^[Vv]ector<(.+)>$', t)
    if m:
        return '[%s]' % swift_type(m.group(1))
    if t in PRIM:
        return PRIM[t]
    if t == 'Bool':
        return 'Api.Bool'
    if t in ('X', '!X'):
        return 'Buffer'
    return swift_type_name(t)


VECTOR_ELEM_SIG = {'int': -1471112230, 'long': 570911930, 'string': -1255641564, 'bytes': -1255641564, 'double': 0}


def serialize_value(expr, t, indent, is_function):
    """Lines serializing `expr` of TL type t."""
    pad = ' ' * indent
    m = re.match(r'^[Vv]ector<(.+)>$', t)
    if m:
        et = m.group(1)
        lines = [pad + 'buffer.appendInt32(481674261)',
                 pad + 'buffer.appendInt32(Int32(%s.count))' % expr,
                 pad + 'for item in %s {' % expr]
        lines += serialize_value('item', et, indent + 4, is_function)
        lines.append(pad + '}')
        return lines
    if t == 'int':
        return [pad + 'serializeInt32(%s, buffer: buffer, boxed: false)' % expr]
    if t == 'long':
        return [pad + 'serializeInt64(%s, buffer: buffer, boxed: false)' % expr]
    if t == 'double':
        return [pad + 'serializeDouble(%s, buffer: buffer, boxed: false)' % expr]
    if t == 'string':
        return [pad + 'serializeString(%s, buffer: buffer, boxed: false)' % expr]
    if t == 'bytes':
        return [pad + 'serializeBytes(%s, buffer: buffer, boxed: false)' % expr]
    if t == 'int256':
        return [pad + 'serializeInt256(%s, buffer: buffer, boxed: false)' % expr]
    if t == '#':
        return [pad + 'serializeInt32(%s, buffer: buffer, boxed: false)' % expr]
    if t in ('X', '!X'):
        return [pad + 'buffer.appendBuffer(%s)' % expr]
    return [pad + '%s.serialize(buffer, true)' % expr]


def parse_value(var, t, indent):
    pad = ' ' * indent
    m = re.match(r'^[Vv]ector<(.+)>$', t)
    if m:
        et = m.group(1)
        sig = VECTOR_ELEM_SIG.get(et, 0)
        return [pad + 'if let _ = reader.readInt32() {',
                pad + '    %s = Api.parseVector(reader, elementSignature: %d, elementType: %s.self)' % (var, sig, swift_type(et)),
                pad + '}']
    if t in ('int', '#'):
        return [pad + '%s = reader.readInt32()' % var]
    if t == 'long':
        return [pad + '%s = reader.readInt64()' % var]
    if t == 'double':
        return [pad + '%s = reader.readDouble()' % var]
    if t == 'string':
        return [pad + '%s = parseString(reader)' % var]
    if t == 'bytes':
        return [pad + '%s = parseBytes(reader)' % var]
    if t == 'int256':
        return [pad + '%s = parseInt256(reader)' % var]
    return [pad + 'if let signature = reader.readInt32() {',
            pad + '    %s = Api.parse(reader, signature: signature) as? %s' % (var, swift_type(t)),
            pad + '}']


def flag_cond(flags_expr, bit):
    return 'Int(%s) & Int(1 << %d) != 0' % (flags_expr, bit)


def indirect_types(types):
    """A type is emitted as `indirect enum` if it is recursive, or directly (not through a Vector)
    contains a recursive type. Matches the existing generated code exactly."""
    def refs(t):
        out = set()
        for c in types.get(t, []):
            for p in c.fields:
                if re.match(r'^[Vv]ector<', p.type):
                    continue
                if p.type in types:
                    out.add(p.type)
        return out
    closure = {}
    for t in types:
        seen = set()
        stack = list(refs(t))
        while stack:
            x = stack.pop()
            if x in seen:
                continue
            seen.add(x)
            stack += refs(x)
        closure[t] = seen
    recursive = {t for t in types if t in closure[t]}
    return {t for t in types if t in recursive or (closure[t] & recursive)}


def gen_type(result, cons, indirect=False):
    cons = sorted(cons, key=lambda c: c.short)
    if '.' in result:
        ns, tname = result.split('.', 1)
        header = 'public extension Api.%s {' % ns
    else:
        tname = result
        header = 'public extension Api {'
    out = [header, '    %senum %s: TypeConstructorDescription {' % ('indirect ' if indirect else '', tname)]
    for c in cons:
        fs = c.fields
        if not fs:
            continue
        out.append('        public class Cons_%s: TypeConstructorDescription {' % c.short)
        for p in fs:
            opt = '?' if p.flag else ''
            out.append('            public var %s: %s%s' % (p.name, swift_type(p.type), opt))
        out.append('            public init(%s) {' % ', '.join('%s: %s%s' % (p.name, swift_type(p.type), '?' if p.flag else '') for p in fs))
        for p in fs:
            out.append('                self.%s = %s' % (p.name, p.name))
        out.append('            }')
        out.append('            public func descriptionFields() -> (String, [(String, ConstructorParameterDescription)]) {')
        out.append('                return ("%s", [%s])' % (c.short, ', '.join('("%s", ConstructorParameterDescription(self.%s))' % (p.name, p.name) for p in fs)))
        out.append('            }')
        out.append('        }')
    for c in cons:
        if c.fields:
            out.append('        case %s(Cons_%s)' % (c.short, c.short))
        else:
            out.append('        case %s' % c.short)
    out.append('')
    out.append('        public func serialize(_ buffer: Buffer, _ boxed: Swift.Bool) {')
    out.append('            switch self {')
    for c in cons:
        if c.fields:
            out.append('            case .%s(let _data):' % c.short)
        else:
            out.append('            case .%s:' % c.short)
        out.append('                if boxed {')
        out.append('                    buffer.appendInt32(%d)' % c.id)
        out.append('                }')
        for p in c.fields:
            expr = '_data.%s' % p.name
            if p.flag:
                out.append('                if %s {' % flag_cond('_data.%s' % p.flag[0], p.flag[1]))
                out += serialize_value(expr + '!', p.type, 20, False)
                out.append('                }')
            else:
                out += serialize_value(expr, p.type, 16, False)
        out.append('                break')
    out.append('            }')
    out.append('        }')
    out.append('')
    out.append('        public func descriptionFields() -> (String, [(String, ConstructorParameterDescription)]) {')
    out.append('            switch self {')
    for c in cons:
        if c.fields:
            out.append('            case .%s(let _data):' % c.short)
            out.append('                return ("%s", [%s])' % (c.short, ', '.join('("%s", ConstructorParameterDescription(_data.%s))' % (p.name, p.name) for p in c.fields)))
        else:
            out.append('            case .%s:' % c.short)
            out.append('                return ("%s", [])' % c.short)
    out.append('            }')
    out.append('        }')
    out.append('')
    full = swift_type_name(result)
    for c in cons:
        out.append('        public static func parse_%s(_ reader: BufferReader) -> %s? {' % (c.short, tname))
        fs = c.fields
        if not fs:
            out.append('            return %s.%s' % (full, c.short))
            out.append('        }')
            continue
        idx = {p.plain_name: i + 1 for i, p in enumerate(fs)}
        for i, p in enumerate(fs):
            v = '_%d' % (i + 1)
            out.append('            var %s: %s?' % (v, swift_type(p.type)))
            if p.flag:
                fv = '_%d' % idx[p.flag[0]]
                out.append('            if %s {' % flag_cond('%s ?? 0' % fv, p.flag[1]))
                out += parse_value(v, p.type, 16)
                out.append('            }')
            else:
                out += parse_value(v, p.type, 12)
        for i, p in enumerate(fs):
            v = '_%d' % (i + 1)
            if p.flag:
                fv = '_%d' % idx[p.flag[0]]
                out.append('            let _c%d = (Int(%s ?? 0) & Int(1 << %d) == 0) || %s != nil' % (i + 1, fv, p.flag[1], v))
            else:
                out.append('            let _c%d = %s != nil' % (i + 1, v))
        out.append('            if %s {' % ' && '.join('_c%d' % (i + 1) for i in range(len(fs))))
        args = ', '.join('%s: _%d%s' % (p.plain_name, i + 1, '' if p.flag else '!') for i, p in enumerate(fs))
        out.append('                return %s.%s(Cons_%s(%s))' % (full, c.short, c.short, args))
        out.append('            }')
        out.append('            else {')
        out.append('                return nil')
        out.append('            }')
        out.append('        }')
    out.append('    }')
    out.append('}')
    return '\n'.join(out)


def result_swift(result):
    m = re.match(r'^[Vv]ector<(.+)>$', result)
    if m:
        return '[%s]' % swift_type(m.group(1))
    if result in ('X', '!X'):
        return 'Buffer'
    return swift_type(result)


def gen_function(f):
    ns = f.ns
    header = 'public extension Api.functions.%s {' % ns if ns else 'public extension Api.functions {'
    fs = f.fields
    rtype = result_swift(f.result)
    args = ', '.join('%s: %s%s' % (p.name, swift_type(p.type), '?' if p.flag else '') for p in fs)
    out = [header]
    out.append('    static func %s(%s) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<%s>) {' % (f.short, args, rtype))
    out.append('        let buffer = Buffer()')
    out.append('        buffer.appendInt32(%d)' % f.id)
    for p in fs:
        if p.flag:
            out.append('        if %s {' % flag_cond(field_name(p.flag[0]) if False else camel(p.flag[0]), p.flag[1]))
            out += serialize_value(p.name + '!', p.type, 12, True)
            out.append('        }')
        else:
            out += serialize_value(p.name, p.type, 8, True)
    desc = ', '.join('("%s", ConstructorParameterDescription(%s))' % (p.name, p.name) for p in fs)
    out.append('        return (FunctionDescription(name: "%s", parameters: [%s]), buffer, DeserializeFunctionResponse { (buffer: Buffer) -> %s? in' % (f.name, desc, rtype))
    out.append('            let reader = BufferReader(buffer)')
    out.append('            var result: %s?' % rtype)
    m = re.match(r'^[Vv]ector<(.+)>$', f.result)
    if m:
        et = m.group(1)
        sig = VECTOR_ELEM_SIG.get(et, 0)
        out.append('            if let _ = reader.readInt32() {')
        out.append('                result = Api.parseVector(reader, elementSignature: %d, elementType: %s.self)' % (sig, swift_type(et)))
        out.append('            }')
    else:
        out.append('            if let signature = reader.readInt32() {')
        out.append('                result = Api.parse(reader, signature: signature) as? %s' % rtype)
        out.append('            }')
    out.append('            return result')
    out.append('        })')
    out.append('    }')
    out.append('}')
    return '\n'.join(out)


def registry(types):
    lines = []
    for result in sorted(types, key=lambda r: (r.split('.')[0].lower() if '.' in r else '', r)):
        pass
    for result, cons in types.items():
        for c in cons:
            lines.append((result, c))
    return lines


def main():
    cmd, path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    types, functions = parse_schema(path)
    types.pop('Bool', None)
    res = {'types': {}, 'functions': {}, 'registry': []}
    indirect = indirect_types(types)
    for result, cons in types.items():
        res['types'][result] = gen_type(result, cons, result in indirect)
        for c in cons:
            res['registry'].append('    dict[%d] = { return %s.parse_%s($0) }' % (c.id, swift_type_name(result), c.short))
    for f in functions:
        res['functions'][f.name] = gen_function(f)
    json.dump(res, open(out_path, 'w'), indent=0, ensure_ascii=False)


if __name__ == '__main__':
    main()
