#!/usr/bin/env python3
"""Create a project through the app's headless hook, then build the generated starter."""
import argparse
import pathlib
import plistlib
import struct
import subprocess
import tempfile
import zlib


def write_test_png(path, width=1024, height=1024):
    """Opaque RGB gradient PNG without external image libraries."""
    def chunk(kind, payload):
        return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload) & 0xFFFFFFFF)
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        red = (y * 255) // max(1, height - 1)
        rows.extend(bytes([red, 110, 220]) * width)
    png = b'\x89PNG\r\n\x1a\n'
    png += chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(bytes(rows), 6))
    png += chunk(b'IEND', b'')
    pathlib.Path(path).write_bytes(png)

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
    assert 'CURRENT_PROJECT_VERSION: 1' in spec
    # Standard app icon fallback: no custom icon means a clean asset catalog with
    # no AppIcon.appiconset and no AppIcon build setting.
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: ""' in spec, spec
    assert not (folder / 'StarterApp/Resources/Assets.xcassets/AppIcon.appiconset').exists()
    assert 'App icon: none selected' in create.stdout, create.stdout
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
    assert 'AppIcon.appiconset' not in build.stdout and 'None of the input catalogs contained a matching app icon set' not in build.stdout, build.stdout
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

    # App icon generator path: a supplied 1024 opaque PNG becomes AppIcon.appiconset
    # with the build setting enabled, and the asset catalog must compile.
    icon_png = tmp / 'generated-icon.png'
    write_test_png(icon_png)
    icon_root = tmp / 'icon'
    icon_root.mkdir()
    icon_create = subprocess.run(
        [str(exe), '--create-project-icon', 'IconApp', 'com.example', '18.0', str(icon_root), 'iPhone', str(icon_png)],
        check=True, capture_output=True, text=True,
    )
    assert 'App icon: wrote AppIcon-1024.png' in icon_create.stdout, icon_create.stdout + icon_create.stderr
    icon_folder = icon_root / 'IconApp'
    icon_set = icon_folder / 'IconApp' / 'Resources' / 'Assets.xcassets' / 'AppIcon.appiconset'
    assert (icon_set / 'AppIcon-1024.png').is_file(), 'AppIcon-1024.png missing'
    assert '1024x1024' in (icon_set / 'Contents.json').read_text()
    icon_spec = (icon_folder / 'project.yml').read_text()
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon' in icon_spec, icon_spec
    icon_build = subprocess.run(
        [str(exe), '--verify-simulator', str(icon_folder / 'IconApp.xcodeproj'), 'IconApp', str(icon_root / 'out')],
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in icon_build.stdout, icon_build.stdout
    print('AppIcon.appiconset generation, project setting and asset-catalog compile verified.')

    # Configurable initial version: --version sets MARKETING_VERSION while build stays 1.
    version_root = tmp / 'versioned'
    version_root.mkdir()
    version_create = subprocess.run(
        [str(exe), '--create-project', 'VersionedApp', 'com.example', '18.0', str(version_root), 'iPhone', '--version', '1.4.2'],
        check=True, capture_output=True, text=True,
    )
    version_spec = (version_root / 'VersionedApp' / 'project.yml').read_text()
    assert 'MARKETING_VERSION: 1.4.2' in version_spec, version_spec
    assert 'CURRENT_PROJECT_VERSION: 1' in version_spec, version_spec
    assert 'MARKETING_VERSION: 0.1.0' not in version_spec, version_spec
    assert (version_root / 'VersionedApp' / 'VersionedApp.xcodeproj').is_dir(), version_create.stdout

    bad_version = subprocess.run(
        [str(exe), '--create-project', 'BadVersionApp', 'com.example', '18.0', str(version_root), '--version', 'v1'],
        capture_output=True, text=True,
    )
    assert bad_version.returncode == 1 and 'initial app version' in bad_version.stdout, bad_version.stdout + bad_version.stderr
    assert not (version_root / 'BadVersionApp').exists()
    print('Configurable initial version (--version) verified and invalid versions rejected.')
    print('New project creation, validation, shared scheme, starter build and archive verified.')
