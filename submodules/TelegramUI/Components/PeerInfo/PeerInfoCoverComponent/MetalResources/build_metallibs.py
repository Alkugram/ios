#!/usr/bin/env python3
"""Rebuilds ProfileGift.metallib (devices) and ProfileGiftSimulator.metallib from Telegram 13.3 for macOS.

The drop shaders' source is not public; the macOS app ships them compiled
(PeerInfoUI_PeerInfoUI.bundle/Contents/Resources/default.metallib). `xcrun metal-objdump -d` turns that library into
LLVM IR (one module per function); this script retargets each module to iOS 15 (AIR 2.4) and compiles it again.

    xcrun metal-objdump -d <default.metallib> > peerinfo_shaders.ll
    python3 build_metallibs.py peerinfo_shaders.ll
"""
import os, re, subprocess, sys, tempfile

source = open(sys.argv[1]).read()
here = os.path.dirname(os.path.abspath(__file__))
work = tempfile.mkdtemp()
parts = re.split(r'^0x[0-9a-f]+ -- (\w+):\n', source, flags=re.M)
names = []
for i in range(1, len(parts), 2):
    name, body = parts[i], parts[i + 1]
    body = re.sub(r'air64-apple-macosx[0-9.]+', 'air64-apple-ios15.0.0', body)
    for key in ('air.version', 'air.language_version'):
        m = re.search(r'^!%s = !\{!(\d+)\}' % re.escape(key), body, re.M)
        if m:
            body = re.sub(r'^(!%s = !\{(?:!"Metal", )?)i32 2, i32 \d+, i32 0\}' % m.group(1), r'\1i32 2, i32 4, i32 0}', body, flags=re.M)
    open(os.path.join(work, name + '.ll'), 'w').write(body)
    names.append(name)
for sdk, target, output in (('iphoneos', 'air64-apple-ios15.0', 'ProfileGift.metallib'),
                            ('iphonesimulator', 'air64-apple-ios15.0-simulator', 'ProfileGiftSimulator.metallib')):
    airs = []
    for name in names:
        air = os.path.join(work, '%s-%s.air' % (sdk, name))
        subprocess.check_call(['xcrun', '-sdk', sdk, 'metal', '-target', target, '-c', '-x', 'ir', os.path.join(work, name + '.ll'), '-o', air])
        airs.append(air)
    subprocess.check_call(['xcrun', '-sdk', sdk, 'metallib'] + airs + ['-o', os.path.join(here, output)])
