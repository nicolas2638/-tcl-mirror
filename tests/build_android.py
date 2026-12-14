"""Build TCL Mirror TV with the official Android SDK, without Gradle downloads.

Unsigned CI build:
  ANDROID_HOME=/sdk JAVA_HOME=/jdk17 python3 tests/build_android.py --unsigned

Local signed build additionally requires TCLMIRROR_KEYSTORE and
TCLMIRROR_STOREPASS_FILE, pointing to the existing private signing identity.
A missing signing identity is an error; this script never silently creates one.
"""
from pathlib import Path
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import zipfile
import xml.etree.ElementTree as ET

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--unsigned', action='store_true',
                    help='Build and align only; never read any signing key or password.')
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
sdk_value = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
if not sdk_value:
    raise SystemExit('ANDROID_HOME or ANDROID_SDK_ROOT must point to Android SDK 35.')
sdk = Path(sdk_value)
tools = sdk / 'build-tools/35.0.0'
android = sdk / 'platforms/android-35/android.jar'
for required in (android, tools / 'aapt2', tools / 'd8', tools / 'zipalign', tools / 'lib/apksigner.jar'):
    if not required.is_file():
        raise SystemExit('Missing Android SDK component: ' + str(required))
java = Path(os.environ['JAVA_HOME']) / 'bin/java' if os.environ.get('JAVA_HOME') else Path(shutil.which('java') or '')
if not java.is_file():
    raise SystemExit('A JDK 17+ is required.')
jdk = java.resolve().parent.parent
javac = jdk / 'bin/javac'
if javac.is_file():
    compiler, language = [str(javac)], ['--release', '17']
else:
    # Some prepared runtimes keep jdk.compiler but omit its executable and ct.sym.
    compiler = [str(java), '-m', 'jdk.compiler/com.sun.tools.javac.Main']
    language = ['-source', '17', '-target', '17']
env = dict(os.environ, JAVA_HOME=str(jdk), PATH=str(jdk / 'bin') + os.pathsep + os.environ['PATH'])
output_dir = root / 'output'
output_dir.mkdir(exist_ok=True)

keystore = password_file = None
if not args.unsigned:
    key_value = os.environ.get('TCLMIRROR_KEYSTORE')
    password_value = os.environ.get('TCLMIRROR_STOREPASS_FILE')
    if not key_value or not password_value:
        raise SystemExit('The existing private Android signing identity is required. Use --unsigned for CI.')
    keystore, password_file = Path(key_value), Path(password_value)
    if not keystore.is_file() or not password_file.is_file():
        raise SystemExit('Signing identity missing. No replacement key will be generated.')
    if root == keystore.resolve() or root in keystore.resolve().parents:
        raise SystemExit('Keep the private signing identity outside the source tree.')


def run(*command):
    subprocess.run([str(x) for x in command], check=True, env=env)


with tempfile.TemporaryDirectory(prefix='tclmirror-build-') as tmp:
    work = Path(tmp)
    classes, test_classes, dex = work / 'classes', work / 'tests', work / 'dex'
    classes.mkdir(); test_classes.mkdir(); dex.mkdir()
    main = root / 'android/app/src/main'
    ET.register_namespace('android', 'http://schemas.android.com/apk/res/android')
    manifest = ET.parse(main / 'AndroidManifest.xml')
    manifest.getroot().set('package', 'local.tclmirror')
    manifest.getroot().find('application').set('{http://schemas.android.com/apk/res/android}debuggable', 'false')
    manifest.write(work / 'AndroidManifest.xml', encoding='utf-8', xml_declaration=True)
    run(tools / 'aapt2', 'compile', '--dir', main / 'res', '-o', work / 'resources.zip')
    run(tools / 'aapt2', 'link', '-o', work / 'unsigned.apk', '-I', android,
        '--manifest', work / 'AndroidManifest.xml', '--min-sdk-version', '26',
        '--target-sdk-version', '35', '--version-code', '3', '--version-name', '0.2.0',
        work / 'resources.zip')
    run(*compiler, *language, '-classpath', android, '-d', classes,
        *sorted((main / 'java').rglob('*.java')))
    run(*compiler, *language, '-classpath', classes, '-d', test_classes,
        root / 'tests/PresentationClockTest.java', root / 'tests/PairingSRPTest.java')
    test_classpath = str(classes) + os.pathsep + str(test_classes)
    run(java, '-cp', test_classpath, 'local.tclmirror.PresentationClockTest')
    fixture = json.loads((root / 'tests/pairing_vectors.json').read_text(encoding='utf-8'))
    fields = ['pin', 'salt_hex', 'b_hex', 'nonce_hex', 'A_hex', 'M1_hex', 'M2_hex', 'traffic_key_hex', 'greeting_hex']
    run(java, '-cp', test_classpath, 'local.tclmirror.PairingSRPTest', *[fixture[k] for k in fields])
    run(tools / 'd8', '--release', '--lib', android, '--min-api', '26', '--output', dex,
        *sorted(classes.rglob('*.class')))
    with zipfile.ZipFile(work / 'unsigned.apk', 'a', zipfile.ZIP_DEFLATED) as apk:
        for file in sorted(dex.glob('*.dex')):
            apk.write(file, file.name)
    run(tools / 'zipalign', '-p', '-f', '4', work / 'unsigned.apk', work / 'aligned.apk')
    if args.unsigned:
        output = output_dir / 'TCL-Mirror-TV-0.2.0-unsigned.apk'
        shutil.copyfile(work / 'aligned.apk', output)
        # Enables private local signing after CI; no key is sent to GitHub.
        shutil.copyfile(tools / 'lib/apksigner.jar', output_dir / 'apksigner.jar')
    else:
        output = output_dir / 'TCL-Mirror-TV-0.2.0.apk'
        signer = tools / 'lib/apksigner.jar'
        run(java, '-jar', signer, 'sign', '--ks', keystore, '--ks-key-alias', 'tclmirror',
            '--ks-pass', 'file:' + str(password_file), '--out', output, work / 'aligned.apk')
        run(java, '-jar', signer, 'verify', '--verbose', output)
    run(tools / 'zipalign', '-c', '-v', '4', output)
    run(tools / 'aapt2', 'dump', 'badging', output)
    summary = {
        'application': 'local.tclmirror', 'version': '0.2.0', 'version_code': 3,
        'min_android_api': 26, 'target_android_api': 35, 'apk': output.name,
        'signed': not args.unsigned, 'zipalign': True, 'size_bytes': output.stat().st_size,
        'sha256': hashlib.sha256(output.read_bytes()).hexdigest(),
        'clock_regression_checks': 35, 'srp_pairing_checks': 122, 'device_tests': False,
    }
    (output_dir / 'build-summary.json').write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')
    print('Built:', output)
    print('Unsigned APK requires the existing Android key before installation.' if args.unsigned
          else 'Signed with the existing private identity. Physical TV validation is still required.')
