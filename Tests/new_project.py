#!/usr/bin/env python3
"""Create a project through the app's headless hook, then build the generated starter."""
import argparse
import base64
import json
import pathlib
import plistlib
import shutil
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
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon' in spec, spec
    default_icon_set = folder / 'StarterApp/Resources/Assets.xcassets/AppIcon.appiconset'
    assert (default_icon_set / 'AppIcon-1024.png').is_file()
    assert (default_icon_set / 'AppIcon-1024-dark.png').is_file(), 'Dark appearance icon missing'
    assert (default_icon_set / 'AppIcon-1024-tinted.png').is_file(), 'Tinted/color appearance icon missing'
    default_contents = (default_icon_set / 'Contents.json').read_text()
    assert '1024x1024' in default_contents
    assert '"value" : "dark"' in default_contents and '"value" : "tinted"' in default_contents, default_contents
    assert 'AppIcon-1024-dark.png' in default_contents and 'AppIcon-1024-tinted.png' in default_contents, default_contents
    assert '"appearance" : "luminosity"' in default_contents, default_contents
    assert 'using the bundled default app icon' in create.stdout, create.stdout
    assert 'Light, Dark and Tinted appearance variants' in create.stdout, create.stdout
    default_alpha_check = subprocess.run(['/usr/bin/sips', '-g', 'hasAlpha', str(default_icon_set / 'AppIcon-1024.png'), str(default_icon_set / 'AppIcon-1024-dark.png'), str(default_icon_set / 'AppIcon-1024-tinted.png')], capture_output=True, text=True)
    assert default_alpha_check.stdout.count('hasAlpha: no') == 1 and default_alpha_check.stdout.count('hasAlpha: yes') == 2, default_alpha_check.stdout
    for relative in [
        'StarterApp/App/StarterAppApp.swift',
        'StarterApp/App/ContentView.swift',
        'StarterApp/Resources/Assets.xcassets/AccentColor.colorset/Contents.json',
        '.gitignore',
    ]:
        assert (folder / relative).is_file(), relative
    for directory in ['Models', 'Views', 'Components', 'Store']:
        assert (folder / 'StarterApp' / directory).is_dir(), directory

    # Repair older generated projects whose AppIcon setting was cleared and
    # whose AppIcon set is missing: the standard icon must be restored and used.
    repair_folder = tmp / 'RepairCopy'
    shutil.copytree(folder, repair_folder)
    repair_yml = repair_folder / 'project.yml'
    repair_yml.write_text(repair_yml.read_text().replace('ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon', 'ASSETCATALOG_COMPILER_APPICON_NAME: ""'))
    shutil.rmtree(repair_folder / 'StarterApp' / 'Resources' / 'Assets.xcassets' / 'AppIcon.appiconset')
    repair = subprocess.run([str(exe), '--repair-app-icon', str(repair_folder)], check=True, capture_output=True, text=True)
    assert 'Repaired: true' in repair.stdout, repair.stdout + repair.stderr
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon' in repair_yml.read_text()
    repaired_icon_set = repair_folder / 'StarterApp' / 'Resources' / 'Assets.xcassets' / 'AppIcon.appiconset'
    repaired_icon = repaired_icon_set / 'AppIcon-1024.png'
    assert repaired_icon.is_file() and repaired_icon.stat().st_size > 1000
    assert (repaired_icon_set / 'AppIcon-1024-dark.png').is_file() and (repaired_icon_set / 'AppIcon-1024-tinted.png').is_file(), 'repair must write Dark and Tinted variants'
    repaired_contents = (repaired_icon_set / 'Contents.json').read_text()
    assert '"value" : "dark"' in repaired_contents and '"value" : "tinted"' in repaired_contents, repaired_contents
    repair_pbx = (repair_folder / 'StarterApp.xcodeproj' / 'project.pbxproj').read_text()
    assert 'Assets.xcassets' in repair_pbx and 'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon' in repair_pbx, 'Xcode project was not refreshed with the repaired icon setting'
    repair_again = subprocess.run([str(exe), '--repair-app-icon', str(repair_folder)], check=True, capture_output=True, text=True)
    assert 'Repaired: false' in repair_again.stdout, repair_again.stdout

    duplicate = subprocess.run(
        [str(exe), '--create-project', 'StarterApp', 'com.example', '18.0', str(tmp)],
        capture_output=True, text=True,
    )
    assert duplicate.returncode == 1 and 'already exists' in duplicate.stdout, duplicate.stdout + duplicate.stderr

    # A folder that only contains the saved .iosproject draft (created by Save
    # Project Draft in the destination) must not block Create Project / Create with AI.
    draft_root = tmp / 'draftonly'
    draft_folder = draft_root / 'DraftApp'
    draft_folder.mkdir(parents=True)
    saved_draft = draft_folder / 'DraftApp.iosproject'
    saved_draft.write_text('{"name":"DraftApp"}')
    draft_create = subprocess.run(
        [str(exe), '--create-project', 'DraftApp', 'com.example', '18.0', str(draft_root)],
        check=True, capture_output=True, text=True,
    )
    assert (draft_folder / 'DraftApp.xcodeproj').is_dir(), draft_create.stdout + draft_create.stderr
    assert saved_draft.is_file() and saved_draft.read_text() == '{"name":"DraftApp"}', 'saved draft must be preserved'

    build = subprocess.run(
        [str(exe), '--verify-simulator', str(project), 'StarterApp', str(tmp / 'out')] + ([a.simulator] if a.simulator else []),
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in build.stdout, build.stdout
    assert 'None of the input catalogs contained a matching app icon set' not in build.stdout, build.stdout
    archives = list((tmp / 'out').glob('*/App.xcarchive'))
    assert len(archives) == 1, archives
    (built,) = (archives[0] / 'Products/Applications').glob('*.app')
    info = plistlib.load((built / 'Info.plist').open('rb'))
    assert info['CFBundleIdentifier'] == 'com.example.StarterApp'
    assert info['CFBundleShortVersionString'] == '0.1.0'
    assert info['CFBundleVersion'] == '1'
    assert info['CFBundleSupportedPlatforms'] == ['iPhoneSimulator']
    if a.simulator:
        assert 'Launching app in simulator' in build.stdout, build.stdout
        assert "'launch'" in build.stdout, build.stdout
        installed = subprocess.check_output(
            ['/usr/bin/xcrun', 'simctl', 'get_app_container', a.simulator, info['CFBundleIdentifier'], 'app'],
            text=True,
        ).strip()
        assert pathlib.Path(installed).is_dir(), installed
        print('Simulator installation and launch of generated app verified.')

    # Framework plugins: zero-dependency Vanilla WebView end-to-end build and
    # Capacitor scaffold/project.yml generation (Capacitor 9 SPM).
    web_root = tmp / 'framework-webview'
    web_root.mkdir()
    web_create = subprocess.run(
        [str(exe), '--create-project', 'WebApp', 'com.example', '18.0', str(web_root), 'iPhone',
         '--framework', 'webview', '--device-plugin', 'haptics', '--device-plugin', 'share'],
        check=True, capture_output=True, text=True,
    )
    web_folder = web_root / 'WebApp'
    web_yml = (web_folder / 'project.yml').read_text()
    assert 'path: WebApp/www' in web_yml and 'type: folder' in web_yml and 'buildPhase: resources' in web_yml, web_yml
    assert '          - www' in web_yml, web_yml
    assert 'CapApp-SPM' not in web_yml, web_yml
    for relative in ['WebApp/App/WebAppApp.swift', 'WebApp/App/ContentView.swift', 'WebApp/App/WebViewBridge.swift',
                     'WebApp/www/index.html', 'WebApp/www/styles.css', 'WebApp/www/app.js']:
        assert (web_folder / relative).is_file(), relative
    bridge = (web_folder / 'WebApp/App/WebViewBridge.swift').read_text()
    assert 'case "haptics"' in bridge and 'case "share"' in bridge, bridge
    assert 'case "deviceInfo"' not in bridge and 'case "clipboard"' not in bridge, 'unselected WebView handlers must not be compiled in'
    assert 'nativeBridge' in bridge and 'WKScriptMessageHandler' in bridge, bridge
    assert 'Framework plugin: Vanilla WebView' in web_create.stdout, web_create.stdout
    web_build = subprocess.run(
        [str(exe), '--verify-simulator-fast', str(web_folder / 'WebApp.xcodeproj'), 'WebApp', str(tmp / 'web-out'),
         str(a.simulator)] if a.simulator else
        [str(exe), '--verify-simulator-fast', str(web_folder / 'WebApp.xcodeproj'), 'WebApp', str(tmp / 'web-out')],
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'BUILD SUCCEEDED' in web_build.stdout or 'ARCHIVE SUCCEEDED' in web_build.stdout, web_build.stdout
    web_apps = list((tmp / 'web-out').glob('*/DerivedData/Build/Products/Debug-iphonesimulator/WebApp.app'))
    assert len(web_apps) == 1, web_apps
    assert (web_apps[0] / 'www/index.html').is_file() and (web_apps[0] / 'www/styles.css').is_file(), 'www folder reference must be bundled into the app'
    web_info = plistlib.load((web_apps[0] / 'Info.plist').open('rb'))
    assert web_info['CFBundleIdentifier'] == 'com.example.WebApp', web_info
    print('Vanilla WebView framework project created, bundled www/ and built on the iOS Simulator.')

    cap_root = tmp / 'framework-capacitor'
    cap_root.mkdir()
    cap_create = subprocess.run(
        [str(exe), '--create-project', 'CapApp', 'com.example', '18.0', str(cap_root), 'iPhone',
         '--framework', 'capacitor', '--device-plugin', 'camera', '--device-plugin', 'geolocation', '--iphone-duo'],
        check=True, capture_output=True, text=True,
    )
    cap_folder = cap_root / 'CapApp'
    cap_yml = (cap_folder / 'project.yml').read_text()
    assert 'packages:' in cap_yml and 'CapApp-SPM:' in cap_yml and 'path: ios/App/CapApp-SPM' in cap_yml, cap_yml
    assert '- package: CapApp-SPM' in cap_yml and 'product: CapApp-SPM' in cap_yml, cap_yml
    assert 'path: ios/App/App/public' in cap_yml and 'path: ios/App/App/capacitor.config.json' in cap_yml, cap_yml
    assert 'INFOPLIST_KEY_NSCameraUsageDescription' in cap_yml and 'INFOPLIST_KEY_NSLocationWhenInUseUsageDescription' in cap_yml, cap_yml
    assert 'NSHapticsUsageDescription' not in cap_yml, cap_yml
    cap_pkg = json.loads((cap_folder / 'package.json').read_text())
    for dependency in ['@capacitor/core', '@capacitor/ios', '@capacitor/camera', '@capacitor/geolocation']:
        assert dependency in cap_pkg['dependencies'], cap_pkg
    assert '@capacitor/cli' in cap_pkg['devDependencies'], cap_pkg
    assert '@capacitor/haptics' not in cap_pkg['dependencies'], cap_pkg
    assert '@erkamyaman/capacitor-foldable' in cap_pkg['dependencies'], cap_pkg
    cap_config = json.loads((cap_folder / 'capacitor.config.json').read_text())
    assert cap_config['appId'] == 'com.example.CapApp' and cap_config['appName'] == 'CapApp' and cap_config['webDir'] == 'CapApp/www', cap_config
    for relative in ['CapApp/App/CapAppApp.swift', 'CapApp/App/ContentView.swift', 'CapApp/App/CapacitorBridgeView.swift',
                     'CapApp/www/index.html', 'CapApp/www/foldable.css', 'CapApp/www/foldable.js',
                     'ios/App/CapApp-SPM/Package.swift', 'ios/App/App/public/index.html',
                     'ios/App/App/public/foldable.css', 'ios/App/App/public/foldable.js',
                     'ios/App/App/capacitor.config.json', 'ios/App/App.xcodeproj/project.pbxproj']:
        assert (cap_folder / relative).is_file(), relative
    cap_bridge = (cap_folder / 'CapApp/App/CapacitorBridgeView.swift').read_text()
    assert 'FoldableBridgeViewController' in cap_bridge and 'import FoldablePlugin' in cap_bridge and 'UIViewControllerRepresentable' in cap_bridge, cap_bridge
    cap_index = (cap_folder / 'CapApp/www/index.html').read_text()
    assert 'foldable.css' in cap_index and 'foldable.js' in cap_index and 'duo-layout' in cap_index and 'fold-status' in cap_index, cap_index
    cap_fold_css = (cap_folder / 'CapApp/www/foldable.css').read_text()
    assert '--fold-left' in cap_fold_css and '.fold-horizontal' in cap_fold_css, cap_fold_css
    cap_fold_js = (cap_folder / 'CapApp/www/foldable.js').read_text()
    assert 'Capacitor.Plugins.Foldable' in cap_fold_js and 'getFoldState' in cap_fold_js and 'foldStateChange' in cap_fold_js, cap_fold_js
    assert 'Framework plugin: Capacitor' in cap_create.stdout, cap_create.stdout
    assert (cap_folder / 'CapApp.xcodeproj').is_dir(), 'XcodeGen must generate the root Capacitor project'
    cap_check = subprocess.run([str(exe), '--framework-check', 'capacitor'], capture_output=True, text=True)
    assert 'Framework: Capacitor' in cap_check.stdout and 'Node.js' in cap_check.stdout and 'Xcode' in cap_check.stdout, cap_check.stdout
    print('Capacitor framework project.yml, package.json, bridge scaffold, iPhone Duo foldable files and requirement check verified.')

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
    assert (icon_set / 'AppIcon-1024-dark.png').is_file() and (icon_set / 'AppIcon-1024-tinted.png').is_file(), 'generated icon Dark/Tinted variants missing'
    icon_contents = (icon_set / 'Contents.json').read_text()
    assert '1024x1024' in icon_contents and '"value" : "dark"' in icon_contents and '"value" : "tinted"' in icon_contents, icon_contents
    assert (icon_set / 'AppIcon-1024-dark.png').stat().st_size > 1000 and (icon_set / 'AppIcon-1024-tinted.png').stat().st_size > 1000
    icon_spec = (icon_folder / 'project.yml').read_text()
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon' in icon_spec, icon_spec
    # Existing project with a valid custom Light icon but no Dark/Tinted variants:
    # repair adds the iOS 26 appearance variants and updates Contents.json.
    variant_repair_root = tmp / 'iconvariantrepair'
    shutil.copytree(icon_folder, variant_repair_root / 'IconApp')
    variant_repair = variant_repair_root / 'IconApp'
    variant_set = variant_repair / 'IconApp' / 'Resources' / 'Assets.xcassets' / 'AppIcon.appiconset'
    (variant_set / 'AppIcon-1024-dark.png').unlink()
    (variant_set / 'AppIcon-1024-tinted.png').unlink()
    (variant_set / 'Contents.json').write_text('{"images":[{"filename":"AppIcon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}')
    variant_fixed = subprocess.run([str(exe), '--repair-app-icon', str(variant_repair)], check=True, capture_output=True, text=True)
    assert 'Repaired: true' in variant_fixed.stdout, variant_fixed.stdout + variant_fixed.stderr
    assert (variant_set / 'AppIcon-1024-dark.png').is_file() and (variant_set / 'AppIcon-1024-tinted.png').is_file()
    fixed_contents = (variant_set / 'Contents.json').read_text()
    assert '"value" : "dark"' in fixed_contents and '"value" : "tinted"' in fixed_contents, fixed_contents
    icon_build = subprocess.run(
        [str(exe), '--verify-simulator', str(icon_folder / 'IconApp.xcodeproj'), 'IconApp', str(icon_root / 'out')],
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in icon_build.stdout, icon_build.stdout
    icon_car = list((icon_root / 'out').glob('*/App.xcarchive/Products/Applications/*.app/Assets.car'))
    assert icon_car, icon_build.stdout
    asset_info = subprocess.run(['/usr/bin/xcrun', 'assetutil', '--info', str(icon_car[0])], check=True, capture_output=True, text=True)
    assert 'UIAppearanceDark' in asset_info.stdout and 'ISAppearanceTintable' in asset_info.stdout, asset_info.stdout
    assert 'AppIcon-1024-dark.png' in asset_info.stdout and 'AppIcon-1024-tinted.png' in asset_info.stdout, asset_info.stdout
    print('AppIcon.appiconset generation (Light, Dark, Tinted iOS 26 appearances compiled into Assets.car), project setting and asset-catalog compile verified.')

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

    # Issue 18: quick version and build number bumps in the Build wizard.
    vfolder = version_root / 'VersionedApp'
    vpbx = vfolder / 'VersionedApp.xcodeproj' / 'project.pbxproj'
    read_initial = subprocess.run([str(exe), '--project-version', str(vfolder)], check=True, capture_output=True, text=True)
    assert 'Version: 1.4.2' in read_initial.stdout and 'Build: 1' in read_initial.stdout, read_initial.stdout

    bump1 = subprocess.run([str(exe), '--bump-build', str(vfolder)], check=True, capture_output=True, text=True)
    assert '1 → 2' in bump1.stdout and 'Regenerated Xcode project: true' in bump1.stdout, bump1.stdout + bump1.stderr
    vyml = (vfolder / 'project.yml').read_text()
    assert 'CURRENT_PROJECT_VERSION: 2' in vyml, vyml
    assert 'MARKETING_VERSION: 1.4.2' in vyml, vyml
    assert 'CURRENT_PROJECT_VERSION = 2;' in vpbx.read_text(), vpbx.read_text()
    assert 'CURRENT_PROJECT_VERSION = 1;' not in vpbx.read_text(), 'stale build number in pbxproj'

    bump2 = subprocess.run([str(exe), '--bump-build', str(vfolder)], check=True, capture_output=True, text=True)
    assert '2 → 3' in bump2.stdout, bump2.stdout + bump2.stderr
    assert 'CURRENT_PROJECT_VERSION: 3' in (vfolder / 'project.yml').read_text()
    assert 'CURRENT_PROJECT_VERSION = 3;' in vpbx.read_text()

    # Plain .xcodeproj projects (no project.yml) are updated in project.pbxproj.
    pbxonly_root = tmp / 'pbxonly'
    pbxonly_root.mkdir()
    pbxonly = pbxonly_root / 'VersionedApp'
    shutil.copytree(vfolder, pbxonly)
    (pbxonly / 'project.yml').unlink()
    pbx_before = pbxonly / 'VersionedApp.xcodeproj' / 'project.pbxproj'
    bump_pbx = subprocess.run([str(exe), '--bump-build', str(pbxonly)], check=True, capture_output=True, text=True)
    assert '3 → 4' in bump_pbx.stdout, bump_pbx.stdout + bump_pbx.stderr
    assert 'CURRENT_PROJECT_VERSION = 4;' in pbx_before.read_text(), pbx_before.read_text()
    pbx_read = subprocess.run([str(exe), '--project-version', str(pbxonly)], check=True, capture_output=True, text=True)
    assert 'Version: 1.4.2' in pbx_read.stdout and 'Build: 4' in pbx_read.stdout, pbx_read.stdout

    # Patch/minor marketing version bumps update both project.yml and the Xcode project.
    patch_bump = subprocess.run([str(exe), '--bump-version', str(vfolder), 'patch'], check=True, capture_output=True, text=True)
    assert '1.4.2 → 1.4.3' in patch_bump.stdout, patch_bump.stdout + patch_bump.stderr
    assert 'MARKETING_VERSION: 1.4.3' in (vfolder / 'project.yml').read_text()
    assert 'MARKETING_VERSION = 1.4.3;' in vpbx.read_text()
    assert 'CURRENT_PROJECT_VERSION: 3' in (vfolder / 'project.yml').read_text()
    minor_bump = subprocess.run([str(exe), '--bump-version', str(vfolder), 'minor'], check=True, capture_output=True, text=True)
    assert '1.4.3 → 1.5.0' in minor_bump.stdout, minor_bump.stdout + minor_bump.stderr
    assert 'MARKETING_VERSION: 1.5.0' in (vfolder / 'project.yml').read_text()
    assert 'MARKETING_VERSION = 1.5.0;' in vpbx.read_text()
    bad_bump = subprocess.run([str(exe), '--bump-version', str(vfolder), 'mega'], capture_output=True, text=True)
    assert bad_bump.returncode == 64 and 'patch, minor, major' in bad_bump.stdout, bad_bump.stdout + bad_bump.stderr
    print('Version/build bumps (project.yml + xcodegen, plain .xcodeproj fallback, patch/minor marketing version) verified.')

    # Edit with AI returning identical files must not write, bump the version or commit.
    noop_root = tmp / 'nooped'
    noop_root.mkdir()
    subprocess.run([str(exe), '--create-project', 'NoopEdit', 'com.example', '18.0', str(noop_root), 'iPhone'], check=True, capture_output=True, text=True)
    noop_folder = noop_root / 'NoopEdit'
    if not (noop_folder / '.git').exists():
        subprocess.run(['/usr/bin/git', 'init', '-q', '-b', 'main'], cwd=noop_folder, check=True)
    subprocess.run(['/usr/bin/git', 'config', 'user.name', 'Test User'], cwd=noop_folder, check=True)
    subprocess.run(['/usr/bin/git', 'config', 'user.email', 'test@example.com'], cwd=noop_folder, check=True)
    if subprocess.run(['/usr/bin/git', 'rev-parse', '--verify', 'HEAD'], cwd=noop_folder, capture_output=True).returncode != 0:
        subprocess.run(['/usr/bin/git', 'add', '-A'], cwd=noop_folder, check=True)
        subprocess.run(['/usr/bin/git', 'commit', '-q', '-m', 'Initial commit'], cwd=noop_folder, check=True)
    noop_head = subprocess.run(['/usr/bin/git', 'rev-parse', 'HEAD'], cwd=noop_folder, check=True, capture_output=True, text=True).stdout.strip()
    noop_yml_before = (noop_folder / 'project.yml').read_text()
    noop_apply = subprocess.run([str(exe), '--apply-edit-same', str(noop_folder / 'NoopEdit.xcodeproj'), 'App/ContentView.swift'], capture_output=True, text=True)
    assert noop_apply.returncode == 1 and 'No changes were made' in noop_apply.stdout, noop_apply.stdout + noop_apply.stderr
    noop_head_after = subprocess.run(['/usr/bin/git', 'rev-parse', 'HEAD'], cwd=noop_folder, check=True, capture_output=True, text=True).stdout.strip()
    assert noop_head_after == noop_head, 'unchanged Edit with AI must not create a new Git commit'
    assert (noop_folder / 'project.yml').read_text() == noop_yml_before, 'unchanged Edit with AI must not bump MARKETING_VERSION'
    noop_status = subprocess.run(['/usr/bin/git', 'status', '--porcelain'], cwd=noop_folder, check=True, capture_output=True, text=True).stdout.strip()
    assert noop_status == '', 'unchanged Edit with AI must leave the working tree clean: ' + noop_status
    print('Unchanged Edit with AI: no file writes, no version bump and no Git commit verified.')

    # Developer identity: every created app gets the exact canonical name and saved logo.
    identity_root = tmp / 'identity'
    identity_root.mkdir()
    identity_logo = identity_root / 'devlogo.png'
    write_test_png(identity_logo, 96, 96)
    identity_create = subprocess.run(
        [str(exe), '--create-project', 'IdentityApp', 'com.example', '18.0', str(identity_root), 'iPhone',
         '--developer-name', 'JPH systems', '--developer-logo', str(identity_logo)],
        check=True, capture_output=True, text=True,
    )
    assert 'Developer identity: included "JPHsystems"' in identity_create.stdout, identity_create.stdout + identity_create.stderr
    identity_app = identity_root / 'IdentityApp' / 'IdentityApp'
    identity_about = (identity_app / 'Components' / 'DeveloperAboutView.swift').read_text()
    assert 'private let developerName: String? = "JPHsystems"' in identity_about, identity_about
    assert 'JPH systems' not in identity_about and 'JPH Systems' not in identity_about, identity_about
    assert 'private let hasDeveloperLogo = true' in identity_about, identity_about
    assert 'Image("DeveloperLogo")' in identity_about, identity_about
    logo_set = identity_app / 'Resources' / 'Assets.xcassets' / 'DeveloperLogo.imageset'
    assert (logo_set / 'Contents.json').is_file() and (logo_set / 'DeveloperLogo.png').is_file(), list(logo_set.iterdir())
    assert (logo_set / 'DeveloperLogo.png').read_bytes() == identity_logo.read_bytes(), 'saved logo bytes must be bundled unchanged'
    identity_content = (identity_app / 'App' / 'ContentView.swift').read_text()
    assert 'DeveloperAboutView()' in identity_content and 'showDeveloperAbout' in identity_content, identity_content
    identity_build = subprocess.run(
        ['xcodebuild', '-project', str(identity_root / 'IdentityApp' / 'IdentityApp.xcodeproj'), '-scheme', 'IdentityApp',
         '-configuration', 'Debug', '-destination', 'generic/platform=iOS Simulator', '-derivedDataPath', str(identity_root / 'build'),
         'ARCHS=arm64', 'ONLY_ACTIVE_ARCH=YES', 'CODE_SIGNING_ALLOWED=NO', 'build'],
        capture_output=True, text=True,
    )
    assert identity_build.returncode == 0 and '** BUILD SUCCEEDED **' in identity_build.stdout + identity_build.stderr, identity_build.stdout + identity_build.stderr
    print('Developer identity: canonical JPHsystems name, bundled DeveloperLogo asset, DeveloperAboutView and starter About sheet verified and built.')

    # Swift Package Manager dependencies (issue 26): curated/custom packages are
    # written to project.yml (packages: + target dependencies:) before XcodeGen
    # and XcodeGen links the package product into the app target.
    spm_root = tmp / 'spm'
    spm_root.mkdir()
    spm_create = subprocess.run(
        [str(exe), '--create-project', 'SpmApp', 'com.example', '18.0', str(spm_root), 'iPhone',
         '--package', 'https://github.com/apple/swift-markdown.git|0.4.0|Markdown'],
        check=True, capture_output=True, text=True,
    )
    assert 'SPM packages added to project.yml: Markdown (Markdown) from 0.4.0' in spm_create.stdout, spm_create.stdout + spm_create.stderr
    spm_folder = spm_root / 'SpmApp'
    spm_spec = (spm_folder / 'project.yml').read_text()
    assert 'packages:\n  Markdown:\n    url: "https://github.com/apple/swift-markdown.git"\n    from: "0.4.0"\ntargets:' in spm_spec, spm_spec
    assert '    dependencies:\n      - package: Markdown\n        product: Markdown\n    settings:' in spm_spec, spm_spec
    spm_pbx = (spm_folder / 'SpmApp.xcodeproj' / 'project.pbxproj').read_text()
    assert 'XCRemoteSwiftPackageReference "swift-markdown"' in spm_pbx, spm_pbx
    assert 'XCSwiftPackageProductDependency' in spm_pbx and 'productName = Markdown;' in spm_pbx, spm_pbx
    assert 'Markdown in Frameworks' in spm_pbx, 'SPM product is not linked in the app Frameworks build phase'
    spm_bad = subprocess.run(
        [str(exe), '--create-project', 'BadSpmApp', 'com.example', '18.0', str(spm_root), 'iPhone',
         '--package', 'http://github.com/example/repo.git|1.0.0|BadPkg'],
        capture_output=True, text=True,
    )
    assert spm_bad.returncode != 0 and 'Invalid --package' in spm_bad.stdout, spm_bad.stdout + spm_bad.stderr
    assert not (spm_root / 'BadSpmApp').exists()
    print('SPM package preset generation into project.yml, XcodeGen package product linkage and invalid package rejection verified.')

    # Apple Capabilities & Services (issue 13): entitlements, Info.plist keys,
    # WidgetKit extension target and starter files, Live Activities, privacy.
    capability_list = subprocess.run([str(exe), '--list-capabilities'], check=True, capture_output=True, text=True)
    for capability_id in ['iCloud', 'pushNotifications', 'appGroups', 'signInWithApple', 'healthKit', 'associatedDomains', 'inAppPurchase', 'widgets', 'liveActivities', 'camera', 'photoLibrary', 'location', 'notifications', 'faceID']:
        assert capability_id in capability_list.stdout, capability_list.stdout
    cap_root = tmp / 'capabilities'
    cap_root.mkdir()
    cap_create = subprocess.run(
        [str(exe), '--create-project', 'CapApp', 'com.example', '18.0', str(cap_root), 'iPhone',
         '--capability', 'iCloud', '--capability', 'pushNotifications', '--capability', 'appGroups',
         '--capability', 'signInWithApple', '--capability', 'healthKit', '--capability', 'associatedDomains',
         '--capability', 'inAppPurchase', '--capability', 'widgets', '--capability', 'liveActivities',
         '--capability', 'camera', '--capability', 'photoLibrary', '--capability', 'location',
         '--capability', 'notifications', '--capability', 'faceID'],
        check=True, capture_output=True, text=True,
    )
    assert 'Capabilities enabled:' in cap_create.stdout and 'WidgetKit app-extension target CapAppWidget' in cap_create.stdout, cap_create.stdout
    cap_folder = cap_root / 'CapApp'
    cap_spec = (cap_folder / 'project.yml').read_text()
    assert 'CODE_SIGN_ENTITLEMENTS: CapApp/CapApp.entitlements' in cap_spec, cap_spec
    assert 'IOSBA_EXTRA_SIGNING: YES' in cap_spec, 'creating with extra-signing capabilities chooses extra signing'
    assert 'INFOPLIST_KEY_NSSupportsLiveActivities: YES' in cap_spec, cap_spec
    for key in ['NSHealthShareUsageDescription', 'NSHealthUpdateUsageDescription', 'NSCameraUsageDescription', 'NSPhotoLibraryUsageDescription', 'NSLocationWhenInUseUsageDescription', 'NSFaceIDUsageDescription']:
        assert f'INFOPLIST_KEY_{key}:' in cap_spec, (key, cap_spec)
    assert '  CapAppWidget:\n    type: app-extension\n    platform: iOS' in cap_spec, cap_spec
    assert 'PRODUCT_BUNDLE_IDENTIFIER: com.example.CapApp.widget' in cap_spec, cap_spec
    assert 'CODE_SIGN_ENTITLEMENTS: CapAppWidget.entitlements' in cap_spec, cap_spec
    assert '- target: CapAppWidget' in cap_spec and 'embed: true' in cap_spec, cap_spec
    assert 'ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME: WidgetBackground' in cap_spec, cap_spec
    assert '      - Shared' in cap_spec, cap_spec
    cap_entitlements = plistlib.load((cap_folder / 'CapApp' / 'CapApp.entitlements').open('rb'))
    for entitlement_key in ['com.apple.developer.ubiquity-kvstore-identifier', 'aps-environment', 'com.apple.developer.aps-environment', 'com.apple.security.application-groups', 'com.apple.developer.applesignin', 'com.apple.developer.healthkit', 'com.apple.developer.associated-domains']:
        assert entitlement_key in cap_entitlements, (entitlement_key, cap_entitlements)
    assert 'com.apple.developer.icloud-services' not in cap_entitlements and 'com.apple.developer.icloud-container-identifiers' not in cap_entitlements, 'iCloud uses key-value sync without a CloudKit container entitlement'
    assert cap_entitlements['com.apple.developer.ubiquity-kvstore-identifier'] == '$(TeamIdentifierPrefix)$(CFBundleIdentifier)', cap_entitlements
    assert cap_entitlements['aps-environment'] == 'development' and cap_entitlements['com.apple.developer.aps-environment'] == 'development', cap_entitlements
    assert 'com.apple.developer.in-app-payments' not in cap_entitlements, 'StoreKit must not write the Apple Pay entitlement'
    assert cap_entitlements['com.apple.security.application-groups'] == ['group.com.example.CapApp'], cap_entitlements
    assert cap_entitlements['com.apple.developer.healthkit'] is True, cap_entitlements
    widget_file = cap_folder / 'CapAppWidget' / 'CapAppWidget.swift'
    assert widget_file.is_file(), 'widget starter file missing'
    widget_source = widget_file.read_text()
    assert 'WidgetBundle' in widget_source and 'TimelineProvider' in widget_source and '@main' in widget_source, widget_source
    assert 'containerBackground(.fill.tertiary, for: .widget)' in widget_source and 'CapAppWidgetLiveActivity()' in widget_source, widget_source
    assert (cap_folder / 'CapAppWidget' / 'Assets.xcassets' / 'WidgetBackground.colorset' / 'Contents.json').is_file(), 'widget background color asset missing'
    assert (cap_folder / 'CapAppWidget' / 'Assets.xcassets' / 'AccentColor.colorset' / 'Contents.json').is_file(), 'widget accent color asset missing'
    live_attributes = cap_folder / 'Shared' / 'CapAppLiveActivityAttributes.swift'
    live_widget = cap_folder / 'CapAppWidget' / 'CapAppWidgetLiveActivity.swift'
    assert live_attributes.is_file() and 'ActivityAttributes' in live_attributes.read_text(), 'shared Live Activity attributes missing'
    assert live_widget.is_file() and 'ActivityConfiguration' in live_widget.read_text() and 'DynamicIsland' in live_widget.read_text(), 'Live Activity Dynamic Island widget missing'
    capability_code_files = ['AppCapabilities.swift', 'CloudSyncService.swift', 'PushNotificationService.swift', 'SharedGroupStore.swift', 'AppleSignInService.swift', 'HealthKitService.swift', 'UniversalLinkService.swift', 'StoreKitService.swift', 'WidgetRefreshService.swift', 'LiveActivityController.swift', 'CameraAccessService.swift', 'PhotoLibraryAccessService.swift', 'LocationAccessService.swift', 'NotificationPermissionService.swift', 'FaceIDAccessService.swift']
    capability_code_dir = cap_folder / 'CapApp' / 'Capabilities'
    for code_file in capability_code_files:
        assert (capability_code_dir / code_file).is_file(), f'generated capability code missing: Capabilities/{code_file}'
    manifest_source = (capability_code_dir / 'AppCapabilities.swift').read_text()
    assert 'static let enabled: [AppCapability] = [' in manifest_source and '.iCloud' in manifest_source and '.healthKit' in manifest_source and '.liveActivities' in manifest_source and '.faceID' in manifest_source, manifest_source
    assert 'static let appGroupIdentifier: String? = "group.com.example.CapApp"' in manifest_source and 'static let iCloudContainerIdentifier: String? = nil' in manifest_source and 'static let usesICloudKeyValueStore: Bool = true' in manifest_source, manifest_source
    cloud_sync_source = (capability_code_dir / 'CloudSyncService.swift').read_text()
    assert 'final class CloudSyncService' in cloud_sync_source and 'NSUbiquitousKeyValueStore' in cloud_sync_source and 'CKContainer' not in cloud_sync_source and 'import CloudKit' not in cloud_sync_source, cloud_sync_source
    assert 'struct AppCapabilities' not in manifest_source
    assert 'iOSBuildAssistant' not in '\n'.join((capability_code_dir / name).read_text() for name in capability_code_files)
    widget_entitlements = plistlib.load((cap_folder / 'CapAppWidget.entitlements').open('rb'))
    assert widget_entitlements['com.apple.security.application-groups'] == ['group.com.example.CapApp'], widget_entitlements
    cap_build = subprocess.run(
        [str(exe), '--verify-simulator', str(cap_folder / 'CapApp.xcodeproj'), 'CapApp', str(cap_root / 'out')],
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in cap_build.stdout, cap_build.stdout
    cap_archives = list((cap_root / 'out').glob('*/App.xcarchive'))
    assert len(cap_archives) == 1, cap_archives
    (cap_built,) = (cap_archives[0] / 'Products/Applications').glob('*.app')
    cap_info = plistlib.load((cap_built / 'Info.plist').open('rb'))
    assert cap_info.get('NSSupportsLiveActivities') is True, cap_info
    for key in ['NSHealthShareUsageDescription', 'NSHealthUpdateUsageDescription', 'NSCameraUsageDescription', 'NSFaceIDUsageDescription']:
        assert key in cap_info, (key, cap_info)
    assert (cap_built / 'PlugIns' / 'CapAppWidget.appex' / 'Info.plist').is_file(), 'embedded widget extension missing from built app'
    cap_widget_info = plistlib.load((cap_built / 'PlugIns' / 'CapAppWidget.appex' / 'Info.plist').open('rb'))
    assert cap_widget_info.get('NSExtension', {}).get('NSExtensionPointIdentifier') == 'com.apple.widgetkit-extension', cap_widget_info
    bad_capability = subprocess.run(
        [str(exe), '--create-project', 'BadCapApp', 'com.example', '18.0', str(cap_root), '--capability', 'notARealCapability'],
        capture_output=True, text=True,
    )
    assert bad_capability.returncode == 64 and 'Unknown capability' in bad_capability.stdout, bad_capability.stdout + bad_capability.stderr
    assert not (cap_root / 'BadCapApp').exists()
    print('Apple capabilities: entitlements, Info.plist keys, WidgetKit extension build and archive verified.')

    # Build & Install project-file loading: --materialize-draft creates the
    # scaffold + Xcode project when loading an .iosproject without .xcodeproj.
    def write_draft(path, **overrides):
        draft = {
            'schemaVersion': 1,
            'name': 'DraftApp',
            'organization': 'com.example',
            'minimum': '18.0',
            'version': '1.2.3',
            'devices': 'iPhone + iPad',
            'destinationPath': str(mat_root),
            'prompt': 'Build a saved draft app',
            'iconDescription': '',
            'generateIcon': False,
            'iconChoice': 'accepted',
            'iconPreviewPNG': base64.b64encode(icon_png.read_bytes()).decode('ascii'),
        }
        draft.update(overrides)
        path.write_text(json.dumps(draft))

    def materialize(draft_path, expect=0):
        return subprocess.run(
            [str(exe), '--materialize-draft', str(draft_path)],
            capture_output=True, text=True, check=expect == 0,
        )

    mat_root = tmp / 'materialize'
    mat_root.mkdir()
    draft_path = mat_root / 'DraftApp.iosproject'
    write_draft(draft_path)
    created = materialize(draft_path)
    draft_folder = mat_root / 'DraftApp'
    draft_project = draft_folder / 'DraftApp.xcodeproj'
    assert draft_project.is_dir(), created.stdout + created.stderr
    assert 'Created: true' in created.stdout and 'Generated: true' in created.stdout, created.stdout
    assert 'Applied the approved app icon' in created.stdout, created.stdout
    assert 'not run automatically' in created.stdout, created.stdout
    assert (draft_project / 'xcshareddata/xcschemes/DraftApp.xcscheme').is_file()
    draft_spec = (draft_folder / 'project.yml').read_text()
    assert 'PRODUCT_BUNDLE_IDENTIFIER: com.example.DraftApp' in draft_spec, draft_spec
    assert 'MARKETING_VERSION: 1.2.3' in draft_spec, draft_spec
    assert 'TARGETED_DEVICE_FAMILY: "1,2"' in draft_spec, draft_spec
    assert 'ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon' in draft_spec, draft_spec
    assert (draft_folder / 'DraftApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png').is_file()
    print('Project file with missing Xcode project creates scaffold, icon and project.')

    # Loading the same project file again reuses the existing Xcode project.
    reopened = materialize(draft_path)
    assert 'Created: false' in reopened.stdout and 'Generated: false' in reopened.stdout, reopened.stdout
    assert 'Opened existing Xcode project DraftApp.xcodeproj' in reopened.stdout, reopened.stdout
    print('Project file with an existing Xcode project opens that project.')

    # A folder containing only the .iosproject file (draft saved inside the
    # planned project folder) is reused without overwriting the project file.
    inplace_root = tmp / 'inplace'
    inplace_folder = inplace_root / 'InPlaceApp'
    inplace_folder.mkdir(parents=True)
    inplace_draft = inplace_folder / 'InPlaceApp.iosproject'
    write_draft(inplace_draft, name='InPlaceApp', destinationPath=str(inplace_root), iconChoice='keepCurrent', iconPreviewPNG=None)
    inplace = materialize(inplace_draft)
    assert (inplace_folder / 'InPlaceApp.xcodeproj').is_dir(), inplace.stdout + inplace.stderr
    assert inplace_draft.is_file(), 'the .iosproject file must be preserved'
    assert 'Created: true' in inplace.stdout, inplace.stdout
    assert (inplace_folder / 'InPlaceApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png').is_file(), 'default icon expected for keepCurrent draft'
    print('Project file inside existing folder creates project in place and keeps the file.')

    # A project.yml + sources but missing .xcodeproj: XcodeGen regenerates the
    # Xcode project without touching existing source files.
    shutil.rmtree(draft_project)
    marker = '// keep-existing-source-marker'
    content = draft_folder / 'DraftApp/App/ContentView.swift'
    content.write_text(content.read_text() + '\n' + marker + '\n')
    draft_in_folder = draft_folder / 'DraftApp.iosproject'
    write_draft(draft_in_folder)
    regenerated = materialize(draft_in_folder)
    assert draft_project.is_dir(), regenerated.stdout + regenerated.stderr
    assert 'Created: false' in regenerated.stdout and 'Generated: true' in regenerated.stdout, regenerated.stdout
    assert 'existing Xcode project' not in regenerated.stdout.lower(), regenerated.stdout
    assert marker in content.read_text(), 'existing source must not be overwritten'
    print('Project file with project.yml and missing .xcodeproj regenerates the project.')

    # Existing unrelated files without project.yml are protected.
    unsafe_root = tmp / 'unsafe'
    unsafe_folder = unsafe_root / 'UnsafeApp'
    unsafe_folder.mkdir(parents=True)
    keep = unsafe_folder / 'keep.txt'
    keep.write_text('do not overwrite')
    unsafe_draft = unsafe_root / 'UnsafeApp.iosproject'
    write_draft(unsafe_draft, name='UnsafeApp', destinationPath=str(unsafe_root), iconChoice='pending', iconPreviewPNG=None)
    refused = materialize(unsafe_draft, expect=1)
    assert 'no project.yml or Xcode project' in refused.stdout, refused.stdout + refused.stderr
    assert keep.read_text() == 'do not overwrite' and not (unsafe_folder / 'UnsafeApp.xcodeproj').exists()
    print('Existing unrelated folder without project.yml is left untouched.')

    # Direct Xcode project file pass-through and unsupported file rejection.
    direct = materialize(draft_project)
    assert 'Created: false' in direct.stdout and 'Generated: false' in direct.stdout, direct.stdout
    bad_ext = tmp / 'notes.txt'
    bad_ext.write_text('not a project')
    rejected = materialize(bad_ext, expect=1)
    assert 'Choose an .iosproject project file' in rejected.stdout, rejected.stdout + rejected.stderr
    print('Direct Xcode project loading and unsupported file rejection verified.')

    # A saved draft with selected capabilities materializes entitlements, privacy
    # Info.plist keys and the WidgetKit extension without losing the selection.
    cap_mat_root = tmp / 'capmaterialize'
    cap_mat_root.mkdir()
    cap_draft_path = cap_mat_root / 'CapDraft.iosproject'
    write_draft(cap_draft_path, name='CapDraft', organization='com.example', destinationPath=str(cap_mat_root), capabilities=['appGroups', 'liveActivities'], selectedPermissions=['camera'], iconChoice='keepCurrent', iconPreviewPNG=None)
    cap_mat = materialize(cap_draft_path)
    cap_draft_folder = cap_mat_root / 'CapDraft'
    assert cap_mat.returncode == 0 and 'Created: true' in cap_mat.stdout, cap_mat.stdout + cap_mat.stderr
    assert 'Capabilities enabled:' in cap_mat.stdout, cap_mat.stdout
    cap_draft_spec = (cap_draft_folder / 'project.yml').read_text()
    assert 'CODE_SIGN_ENTITLEMENTS: CapDraft/CapDraft.entitlements' in cap_draft_spec, cap_draft_spec
    assert 'INFOPLIST_KEY_NSSupportsLiveActivities: YES' in cap_draft_spec and 'INFOPLIST_KEY_NSCameraUsageDescription:' in cap_draft_spec, cap_draft_spec
    assert '  CapDraftWidget:\n    type: app-extension' in cap_draft_spec, cap_draft_spec
    cap_draft_entitlements = plistlib.load((cap_draft_folder / 'CapDraft' / 'CapDraft.entitlements').open('rb'))
    assert cap_draft_entitlements.get('com.apple.security.application-groups') == ['group.com.example.CapDraft'], cap_draft_entitlements
    assert (cap_draft_folder / 'CapDraftWidget' / 'CapDraftWidget.swift').is_file()
    assert (cap_draft_folder / 'CapDraftWidget' / 'CapDraftWidgetLiveActivity.swift').is_file()
    assert (cap_draft_folder / 'Shared' / 'CapDraftLiveActivityAttributes.swift').is_file()
    cap_draft_code_dir = cap_draft_folder / 'CapDraft' / 'Capabilities'
    assert (cap_draft_code_dir / 'AppCapabilities.swift').is_file()
    assert 'AppCapabilityConfiguration' in (cap_draft_code_dir / 'AppCapabilities.swift').read_text()
    assert (cap_draft_code_dir / 'SharedGroupStore.swift').is_file()
    assert (cap_draft_code_dir / 'LiveActivityController.swift').is_file()
    assert (cap_draft_code_dir / 'CameraAccessService.swift').is_file()
    assert (cap_draft_folder / 'CapDraft.xcodeproj').is_dir()
    print('Saved draft capabilities materialize entitlements, privacy keys and WidgetKit extension.')

    # Edit with AI (existing project): add capabilities to a project that has
    # none, detect them, then add more incrementally without overwriting custom
    # starter code. The resulting project must archive with its widget target.
    adapt_root = tmp / 'adaptcaps'
    adapt_root.mkdir()
    subprocess.run([str(exe), '--create-project', 'AdaptCaps', 'com.example', '18.0', str(adapt_root), 'iPhone'], check=True, capture_output=True, text=True)
    adapt_folder = adapt_root / 'AdaptCaps'
    before_caps = subprocess.run([str(exe), '--list-project-capabilities', str(adapt_folder)], check=True, capture_output=True, text=True)
    assert before_caps.stdout.strip() == 'none', before_caps.stdout
    adapt_add = subprocess.run([str(exe), '--add-capabilities', str(adapt_folder), 'iCloud', 'appGroups', 'liveActivities', 'camera'], check=True, capture_output=True, text=True)
    assert 'CAPABILITIES ADDED:' in adapt_add.stdout and 'Added capabilities' not in adapt_add.stdout, adapt_add.stdout + adapt_add.stderr
    assert 'Adding capabilities: iCloud' in adapt_add.stdout and 'Live Activities' in adapt_add.stdout, adapt_add.stdout
    adapt_spec = (adapt_folder / 'project.yml').read_text()
    assert 'CODE_SIGN_ENTITLEMENTS: AdaptCaps/AdaptCaps.entitlements' in adapt_spec, adapt_spec
    assert '- path: AdaptCaps' in adapt_spec and '- AdaptCaps.entitlements' in adapt_spec, adapt_spec
    assert '      - Shared' in adapt_spec and '    dependencies:' in adapt_spec and '- target: AdaptCapsWidget' in adapt_spec, adapt_spec
    assert 'INFOPLIST_KEY_NSSupportsLiveActivities: YES' in adapt_spec and 'INFOPLIST_KEY_NSCameraUsageDescription:' in adapt_spec, adapt_spec
    assert '  AdaptCapsWidget:\n    type: app-extension' in adapt_spec, adapt_spec
    assert 'CODE_SIGN_ENTITLEMENTS: AdaptCapsWidget.entitlements' in adapt_spec, adapt_spec
    adapt_ent = plistlib.load((adapt_folder / 'AdaptCaps' / 'AdaptCaps.entitlements').open('rb'))
    assert adapt_ent.get('com.apple.developer.ubiquity-kvstore-identifier') == '$(TeamIdentifierPrefix)$(CFBundleIdentifier)' and 'com.apple.developer.icloud-container-identifiers' not in adapt_ent and adapt_ent.get('com.apple.security.application-groups') == ['group.com.example.AdaptCaps'], adapt_ent
    widget_ent = plistlib.load((adapt_folder / 'AdaptCapsWidget.entitlements').open('rb'))
    assert widget_ent.get('com.apple.security.application-groups') == ['group.com.example.AdaptCaps'], widget_ent
    adapt_code = adapt_folder / 'AdaptCaps' / 'Capabilities'
    for name in ['AppCapabilities.swift', 'CloudSyncService.swift', 'SharedGroupStore.swift', 'LiveActivityController.swift', 'CameraAccessService.swift']:
        assert (adapt_code / name).is_file(), name
    adapt_manifest = (adapt_code / 'AppCapabilities.swift').read_text()
    assert '.iCloud' in adapt_manifest and '.liveActivities' in adapt_manifest and '.camera' in adapt_manifest and '.widgets' in adapt_manifest, adapt_manifest
    assert (adapt_folder / 'Shared' / 'AdaptCapsLiveActivityAttributes.swift').is_file()
    assert (adapt_folder / 'AdaptCapsWidget' / 'AdaptCapsWidget.swift').is_file()
    assert (adapt_folder / 'AdaptCapsWidget' / 'AdaptCapsWidgetLiveActivity.swift').is_file()
    assert (adapt_folder / 'AdaptCaps.xcodeproj').is_dir()
    detected = subprocess.run([str(exe), '--list-project-capabilities', str(adapt_folder)], check=True, capture_output=True, text=True).stdout.strip().split(',')
    assert set(['iCloud', 'appGroups', 'widgets', 'liveActivities', 'camera']).issubset(set(detected)), detected
    # Custom edits in an existing starter file survive adding another capability.
    marker_text = '// custom-cloud-sync-marker\n'
    cloud_file = adapt_code / 'CloudSyncService.swift'
    cloud_file.write_text(cloud_file.read_text() + marker_text)
    adapt_more = subprocess.run([str(exe), '--add-capabilities', str(adapt_folder), 'healthKit', 'pushNotifications'], check=True, capture_output=True, text=True)
    assert 'HealthKitService.swift' in adapt_more.stdout and 'PushNotificationService.swift' in adapt_more.stdout, adapt_more.stdout
    assert cloud_file.read_text().endswith(marker_text), 'existing capability starter file must be preserved'
    adapt_manifest_after = (adapt_code / 'AppCapabilities.swift').read_text()
    assert '.healthKit' in adapt_manifest_after and '.pushNotifications' in adapt_manifest_after and '.iCloud' in adapt_manifest_after, adapt_manifest_after
    detected_after = subprocess.run([str(exe), '--list-project-capabilities', str(adapt_folder)], check=True, capture_output=True, text=True).stdout.strip().split(',')
    assert set(['iCloud', 'appGroups', 'widgets', 'liveActivities', 'camera', 'healthKit', 'pushNotifications']).issubset(set(detected_after)), detected_after
    adapt_build = subprocess.run(
        [str(exe), '--verify-simulator', str(adapt_folder / 'AdaptCaps.xcodeproj'), 'AdaptCaps', str(tmp / 'adapt-out')] + ([a.simulator] if a.simulator else []),
        check=True, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert 'ARCHIVE SUCCEEDED' in adapt_build.stdout, adapt_build.stdout
    print('Editing an existing project adds, detects and preserves Apple capabilities and the result archives.')

    # Reference image CLI support (issue 14): --reference-image-info normalizes
    # a screenshot, and --agent-create accepts --reference-image <path> while
    # rejecting a missing path before any network call.
    ref_png = tmp / 'reference-shot.png'
    write_test_png(ref_png)
    ref_info = subprocess.run([str(exe), '--reference-image-info', str(ref_png)], check=True, capture_output=True, text=True)
    assert 'dimensions=1024x1024' in ref_info.stdout, ref_info.stdout
    assert 'mediaType=image/' in ref_info.stdout and 'Reference image:' in ref_info.stdout, ref_info.stdout
    assert 'base64' not in ref_info.stdout.lower(), 'reference-image-info must not print base64 data'
    huge_root = tmp / 'huge-ref'
    huge_root.mkdir()
    huge_png = huge_root / 'large.png'
    # 2048×1024 opaque PNG should be resized to 1568×784 by the normalizer.
    def write_large_png(path, width=2048, height=1024):
        def chunk(kind, payload):
            return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload) & 0xFFFFFFFF)
        row = bytearray([0])
        row.extend(bytes([30, 120, 220]) * width)
        png = b'\x89PNG\r\n\x1a\n'
        png += chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
        png += chunk(b'IDAT', zlib.compress(bytes(row) * height, 6))
        png += chunk(b'IEND', b'')
        pathlib.Path(path).write_bytes(png)
    write_large_png(huge_png)
    huge_info = subprocess.run([str(exe), '--reference-image-info', str(huge_png)], check=True, capture_output=True, text=True)
    assert 'dimensions=1568x784' in huge_info.stdout, huge_info.stdout
    bad_ref = subprocess.run([str(exe), '--agent-create', 'RefBad', 'com.example', '18.0', str(huge_root), 'iPhone', 'Build an app like the attached screenshot', '--reference-image', str(huge_root / 'missing.png')], capture_output=True, text=True)
    assert bad_ref.returncode == 1 and 'Could not prepare the reference image' in bad_ref.stdout, bad_ref.stdout + bad_ref.stderr
    missing_value = subprocess.run([str(exe), '--agent-create', 'RefBad', 'com.example', '18.0', str(huge_root), 'iPhone', 'Build an app like the attached screenshot', '--reference-image'], capture_output=True, text=True)
    assert missing_value.returncode == 64 and '--reference-image needs a path' in missing_value.stdout, missing_value.stdout + missing_value.stderr
    print('Reference image CLI normalization and --reference-image validation verified.')

    # Optional Swift Testing unit-test target (--include-tests) and repair.
    assert 'bundle.unit-test' not in spec and not (folder / 'StarterAppTests').exists(), 'plain starter must not include a unit-test target by default'
    unit_root = tmp / 'unittests'
    unit_root.mkdir()
    unit_create = subprocess.run(
        [str(exe), '--create-project', 'UnitApp', 'com.example', '18.0', str(unit_root), 'iPhone', '--include-tests'],
        check=True, capture_output=True, text=True,
    )
    unit_folder = unit_root / 'UnitApp'
    unit_yml = (unit_folder / 'project.yml').read_text()
    assert 'type: bundle.unit-test' in unit_yml, unit_yml
    assert '  UnitAppTests:' in unit_yml and '- target: UnitApp' in unit_yml, unit_yml
    assert 'testTargets:' in unit_yml and '- UnitAppTests' in unit_yml, unit_yml
    unit_test_file = unit_folder / 'UnitAppTests' / 'UnitAppTests.swift'
    assert unit_test_file.is_file(), unit_create.stdout + unit_create.stderr
    unit_test_source = unit_test_file.read_text()
    for needle in ['import Testing', '@testable import UnitApp', '@Suite', '@Test', '#expect(']:
        assert needle in unit_test_source, unit_test_source
    assert '@main' not in unit_test_source, unit_test_source
    assert (unit_folder / 'UnitApp.xcodeproj').is_dir(), unit_create.stdout
    unit_scheme = (unit_folder / 'UnitApp.xcodeproj' / 'xcshareddata' / 'xcschemes' / 'UnitApp.xcscheme').read_text()
    assert 'UnitAppTests.xctest' in unit_scheme and 'BlueprintName = "UnitAppTests"' in unit_scheme, unit_scheme
    unit_list = subprocess.run(['/usr/bin/xcodebuild', '-list', '-project', str(unit_folder / 'UnitApp.xcodeproj'), '-json'], check=True, capture_output=True, text=True)
    unit_list_json = json.loads(unit_list.stdout[unit_list.stdout.index('{'):unit_list.stdout.rindex('}') + 1])
    targets = unit_list_json['project']['targets']
    assert 'UnitApp' in targets and 'UnitAppTests' in targets, targets

    # Existing projects gain the test target cleanly via repairOrEnsureTestTarget.
    repair_tests_folder = tmp / 'RepairTestsCopy'
    shutil.copytree(folder, repair_tests_folder)
    repair_tests = subprocess.run([str(exe), '--repair-test-target', str(repair_tests_folder)], check=True, capture_output=True, text=True)
    assert 'Test target repaired: true' in repair_tests.stdout, repair_tests.stdout + repair_tests.stderr
    repaired_yml = (repair_tests_folder / 'project.yml').read_text()
    assert 'bundle.unit-test' in repaired_yml and 'StarterAppTests' in repaired_yml and 'testTargets:' in repaired_yml, repaired_yml
    assert (repair_tests_folder / 'StarterAppTests' / 'StarterAppTests.swift').is_file()
    repair_tests_again = subprocess.run([str(exe), '--repair-test-target', str(repair_tests_folder)], check=True, capture_output=True, text=True)
    assert 'Test target repaired: false' in repair_tests_again.stdout, repair_tests_again.stdout
    print('Unit-test target creation (Swift Testing starter, bundle.unit-test target, scheme Test action) and repair verified.')

    print('New project creation, validation, shared scheme, starter build and archive verified.')
