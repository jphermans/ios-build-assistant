#!/usr/bin/env python3
"""Create a project through the app's headless hook, then build the generated starter."""
import argparse
import pathlib
import plistlib
import subprocess
import tempfile

p = argparse.ArgumentParser()
p.add_argument('app', type=pathlib.Path)
p.add_argument('--simulator', help='UDID of a test simulator; optional install and readback')
a = p.parse_args()
exe = a.app.resolve() / 'Contents/MacOS' / plistlib.load((a.app / 'Contents/Info.plist').open('rb'))['CFBundleExecutable']

with tempfile.TemporaryDirectory(prefix='ios-builder-newproject-') as tmp:
    tmp = pathlib.Path(tmp)

    invalid = subprocess.run([str(exe), '--create-project', 'Bad Name', 'com.example', '18.0', str(tmp)], capture_output=True, text=True)
    assert invalid.returncode == 1 and 'letters and numbers' in invalid.stdout, invalid.stdout + invalid.stderr

    create = subprocess.run(
        [str(exe), '--create-project', 'StarterApp', 'com.example', '18.0', str(tmp), 'iPhone + iPad'],
        check=True, capture_output=True, text=True,
    )
    folder = tmp / 'StarterApp'
    project = folder / 'StarterApp.xcodeproj'
    assert project.is_dir(), create.stdout + create.stderr
    assert (project / 'xcshareddata/xcschemes/StarterApp.xcscheme').is_file()
    spec = (folder / 'project.yml').read_text()
    assert 'PRODUCT_BUNDLE_IDENTIFIER: com.example.StarterApp' in spec
    assert 'TARGETED_DEVICE_FAMILY: "1,2"' in spec
    assert 'MARKETING_VERSION: 0.1.0' in spec
    for relative in [
        'StarterApp/App/StarterAppApp.swift',
        'StarterApp/App/ContentView.swift',
        'StarterApp/Resources/Assets.xcassets/AccentColor.colorset/Contents.json',
        '.gitignore',
    ]:
        assert (folder / relative).is_file(), relative
    for directory in ['Models', 'Views', 'Components', 'Store']:
        assert (folder / 'StarterApp' / directory).is_dir(), directory

    duplicate = subprocess.run(
        [str(exe), '--create-project', 'StarterApp', 'com.example', '18.0', str(tmp)],
        capture_output=True, text=True,
    )
    assert duplicate.returncode == 1 and 'already exists' in duplicate.stdout, duplicate.stdout + duplicate.stderr

    build = subprocess.run(
        [str(exe), '--verify-simulator', str(project), 'StarterApp', str(tmp / 'out')] + ([a.simulator] if a.simulator else []),
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in build.stdout, build.stdout
    archives = list((tmp / 'out').glob('*/App.xcarchive'))
    assert len(archives) == 1, archives
    (built,) = (archives[0] / 'Products/Applications').glob('*.app')
    info = plistlib.load((built / 'Info.plist').open('rb'))
    assert info['CFBundleIdentifier'] == 'com.example.StarterApp'
    assert info['CFBundleShortVersionString'] == '0.1.0'
    assert info['CFBundleVersion'] == '1'
    assert info['CFBundleSupportedPlatforms'] == ['iPhoneSimulator']
    if a.simulator:
        installed = subprocess.check_output(
            ['/usr/bin/xcrun', 'simctl', 'get_app_container', a.simulator, info['CFBundleIdentifier'], 'app'],
            text=True,
        ).strip()
        assert pathlib.Path(installed).is_dir(), installed
        print('Simulator installation of generated app verified via installed app container.')
    print('New project creation, validation, shared scheme, starter build and archive verified.')
