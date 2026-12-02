#!/usr/bin/env python3
"""Check the signed production binary boundary without launching an App or Runner."""
import argparse
import plistlib
import subprocess
from pathlib import Path


def check_binary(binary):
    symbols = subprocess.run(['/usr/bin/nm', '-j', str(binary)], check=True,
                             capture_output=True, timeout=20).stdout
    names = subprocess.run(['/usr/bin/xcrun', 'swift-demangle', '--compact'],
                           input=symbols, check=True, capture_output=True, timeout=20).stdout.decode()
    for own, peer in [('bi_capture_self_diagnostic', 'bi_capture_peer_diagnostic'),
                      ('KernelIdentityBridge.checkSelf', 'KernelIdentityBridge.checkPeer')]:
        assert own in names and peer in names, 'missing running-process identity checks'
    for unexpected in ('BundleResourcePin', 'OfflineBundleContract', 'KernelIdentityBridge.checkResources'):
        assert unexpected not in names, f'production runtime contains whole-app inspection: {unexpected}'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    app = parser.parse_args().app.resolve(strict=True)
    browser = app / 'Contents/Helpers/Safarier AI Browser.app'
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)],
                   check=True, timeout=20)
    for bundle, identifier, name in [(app, 'sh.safarier.app', 'Safarier AI'),
                                      (browser, 'sh.safarier.browser', 'Safarier AI Browser')]:
        info = plistlib.loads((bundle / 'Contents/Info.plist').read_bytes())
        assert (info['CFBundleIdentifier'], info['CFBundleExecutable']) == (identifier, name)
        check_binary(bundle / 'Contents/MacOS' / name)
    print('PASS: signed Manager and Runner retain executable/peer checks without the runtime bundle scanner')


if __name__ == '__main__':
    main()
