"""Independent Python -> Java and Java -> Python AES-GCM wire checks.
Requires a JDK 17+ and Python cryptography. No TV or Apple SDK needed.
"""
from pathlib import Path
import struct
import subprocess
import tempfile
import json
import shutil
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

root = Path(__file__).resolve().parents[1]
key, challenge, nonce = bytes(range(32)), bytes(range(32, 48)), bytes(range(12))
javac = [shutil.which('javac')] if shutil.which('javac') else ['java', '-m', 'jdk.compiler/com.sun.tools.javac.Main']
language = ['--release', '17'] if shutil.which('javac') else ['-source', '17', '-target', '17']
with tempfile.TemporaryDirectory() as folder:
    work = Path(folder)
    plain = struct.pack('>QBQ', 0, 1, 123456) + challenge
    box = nonce + AESGCM(key).encrypt(nonce, plain, b'TCLM2-iOS' + challenge)
    (work / 'input.bin').write_bytes(struct.pack('>I', len(box)) + box)
    main = root / 'android/app/src/main/java/local/tclmirror'
    subprocess.run(javac + language + ['-d', str(work),
        str(main / 'Wire.java'), str(main / 'PairingSRP.java'), str(main / 'PairingGate.java'),
        str(root / 'tests/WireTest.java'), str(root / 'tests/PairingSRPTest.java')], check=True)
    fixture = json.loads((root / 'tests/pairing_vectors.json').read_text())
    fields = ['pin', 'salt_hex', 'b_hex', 'nonce_hex', 'A_hex', 'M1_hex', 'M2_hex', 'traffic_key_hex', 'greeting_hex']
    subprocess.run(['java', '-cp', str(work), 'local.tclmirror.PairingSRPTest'] + [fixture[k] for k in fields], check=True)
    subprocess.run(['java', '-cp', str(work), 'WireTest', str(work / 'input.bin'), str(work / 'output.bin')], check=True)
    response = (work / 'output.bin').read_bytes()
    size, = struct.unpack('>I', response[:4])
    assert size == len(response) - 4 == 61
    box = response[4:]
    result = AESGCM(key).decrypt(box[:12], box[12:], b'TCLM2-TV' + challenge)
    assert result == struct.pack('>QBQ', 0, 1, 0) + challenge
    print('Independent response authentication and layout: passed')
