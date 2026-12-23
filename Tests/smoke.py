#!/usr/bin/env python3
"""Exercise the GUI's production pipeline with real Xcode tools and a tiny fixture."""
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
fixture = pathlib.Path(__file__).parent.resolve() / 'Fixture'
with tempfile.TemporaryDirectory(prefix='ios-builder-smoke-') as tmp:
    tmp = pathlib.Path(tmp)
    project = tmp / 'Smoke Fixture.xcodeproj'
    subprocess.run(['/opt/homebrew/bin/xcodegen', 'generate', '--spec', str(fixture / 'project.yml'), '--project', str(tmp)], check=True)
    import shutil
    shutil.copy(fixture / 'App.swift', tmp / 'App.swift')
    cmd = [str(exe), '--verify-simulator', str(project), 'Smoke Fixture', str(tmp)]
    rejected = subprocess.run([*cmd[:3], 'Nonexistent scheme', str(tmp)], capture_output=True, text=True)
    assert rejected.returncode == 1 and 'Scheme listing' in rejected.stdout and 'not found' in rejected.stdout, rejected.stdout + rejected.stderr
    result = subprocess.run(cmd + ([a.simulator] if a.simulator else []), check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    assert 'ARCHIVE SUCCEEDED' in result.stdout, result.stdout
    archives = list(tmp.glob('*/App.xcarchive'))
    assert len(archives) == 1, archives
    (built,) = (archives[0] / 'Products/Applications').glob('*.app')
    with (built / 'Info.plist').open('rb') as f:
        info = plistlib.load(f)
    assert info['CFBundleIdentifier'] == 'io.jphsystems.iosbuilder.fixture'
    assert info['CFBundleSupportedPlatforms'] == ['iPhoneSimulator']
    if a.simulator:
        installed = subprocess.check_output(['/usr/bin/xcrun', 'simctl', 'get_app_container', a.simulator, info['CFBundleIdentifier'], 'app'], text=True).strip()
        assert pathlib.Path(installed).is_dir(), installed
        print('Simulator installation verified via installed app container.')
    print('Scheme discovery, invalid scheme, simulator archive and artifact verified.')
    with tempfile.TemporaryDirectory(prefix='ios-builder-smoke-fast-') as fast_tmp:
        fast_tmp = pathlib.Path(fast_tmp)
        fast_project = fast_tmp / 'Smoke Fixture.xcodeproj'
        subprocess.run(['/opt/homebrew/bin/xcodegen', 'generate', '--spec', str(fixture / 'project.yml'), '--project', str(fast_tmp)], check=True)
        shutil.copy(fixture / 'App.swift', fast_tmp / 'App.swift')
        fast_cmd = [str(exe), '--verify-simulator-fast', str(fast_project), 'Smoke Fixture', str(fast_tmp)]
        fast_result = subprocess.run(fast_cmd, check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        assert 'Fast Simulator Debug app:' in fast_result.stdout, fast_result.stdout
        assert not list(fast_tmp.glob('*/App.xcarchive')), 'fast mode must not create an xcarchive'
        fast_apps = list(fast_tmp.glob('*/DerivedData/Build/Products/*-iphonesimulator/*.app'))
        assert len(fast_apps) == 1, fast_apps
        with (fast_apps[0] / 'Info.plist').open('rb') as f:
            fast_info = plistlib.load(f)
        assert fast_info['CFBundleIdentifier'] == 'io.jphsystems.iosbuilder.fixture'
        assert fast_info['CFBundleSupportedPlatforms'] == ['iPhoneSimulator']
        assert (fast_apps[0] / fast_info['CFBundleExecutable']).is_file()
        print('Fast Simulator Debug build verified without archive/export packaging.')
