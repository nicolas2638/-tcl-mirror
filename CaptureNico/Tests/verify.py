"""Contrôles hors ligne. Utiliser Python 3 depuis le dossier CaptureNico."""
from pathlib import Path
from xml.etree import ElementTree as XML
import plistlib, hmac, re, json, struct
project = Path("CaptureNico.xcodeproj/project.pbxproj").read_text()
scheme = XML.parse("CaptureNico.xcodeproj/xcshareddata/xcschemes/CaptureNico.xcscheme")
refs = re.findall(r"^[ ]+([A-F0-9]{24}) = \{",project,re.M)
assert len(refs)==len(set(refs)) and set(re.findall(r"\b[A-F0-9]{24}\b",project))==set(refs)
assert all(n.get("BlueprintIdentifier") in refs for n in scheme.iter("BuildableReference"))
assert all(x.name in project for x in Path("App").glob("*.swift"))
app=plistlib.loads(Path("App/Info.plist").read_bytes())
assert app["UIBackgroundModes"]==["screen-capture"]
assert not {"NSMicrophoneUsageDescription","NSCameraUsageDescription"} & set(app)
assert not plistlib.loads(Path("App/PrivacyInfo.xcprivacy").read_bytes())['NSPrivacyTracking']
for catalog in Path("App/Assets.xcassets").rglob("Contents.json"):
    json.loads(catalog.read_text())
assert struct.unpack(">IIBB", next(Path('App').rglob('Capture.png')).read_bytes()[16:26])==(1024,1024,8,2)
assert Path('Compagnon/Demander.nicocapture').read_bytes()==b"CAPTURE-NICO/1 REQUEST\n"
ps=Path('Compagnon/CaptureNico.ps1').read_text()
swift=Path('Tests/Checks.swift').read_text()
expected = hmac.digest(b'0123456789ABCDEF0123456789ABCDEF',b'CN1|1800000000|9999aaaa1111bbbb2222cccc3333dddd','sha256').hex()
assert expected in ps and expected in swift
assert '49383' in ps and '49383' in Path("App/Logic.swift").read_text()
assert 'startCapture' not in Path("App/Remote.swift").read_text()
all_swift=''.join(p.read_text() for p in Path("App").glob("*.swift"))
assert 'URLSession' not in all_swift and 'connection.send(' not in all_swift
assert all_swift.count('startCapture {')==1 and 'captureMicrophone' not in all_swift
assert 'showsMicrophoneControl = false' in all_swift and '!filter.isMicrophoneEnabled' in all_swift
assert 'showsCameraControl = false' in all_swift and '!filter.isCameraEnabled' in all_swift
print("OK - projet, ressources, autorisations, format de demande et compatibilite du message")
