from pathlib import Path
import xml.etree.ElementTree as ET
import sys
r=Path(sys.argv[1])
a=r/'app/src/main/AndroidManifest.xml'
ns='{http://schemas.android.com/apk/res/android}'
root=ET.parse(a).getroot()
perms={p.get(ns+'name') for p in root.findall('uses-permission')}
assert 'android.permission.REQUEST_INSTALL_PACKAGES' not in perms
assert 'android.permission.KILL_BACKGROUND_PROCESSES' not in perms
assert root.find('application').get(ns+'allowBackup')=='false'
assert root.find('application/service').get(ns+'exported')=='false'
g=(r/'app/build.gradle.kts').read_text()
assert 'minSdk = 28' in g and 'applicationId = "be.nico.tclremote"' in g
s=r/'app/src/main/java'
assert not (s/'com/homekit/tvbridge/update/GitHubUpdater.kt').exists()
service=(s/'com/homekit/tvbridge/service/HomekitTvService.kt').read_text()
assert 'QR: $setupUri' not in service and 'Pairing Code: $pin' not in service
assert 'require(address.isSiteLocalAddress)' in service
assert 'store.resetPairings()' in service
assert 'SecureRandom()' in (s/'com/homekit/tvbridge/auth/HapAuthStore.kt').read_text()
assert 'store,' in service and 'createdAdvertiser,\n                address' in service
factory=(s/'io/github/hapjava/server/impl/StandaloneTvServerFactory.java').read_text()
assert 'localAddress.isSiteLocalAddress()' in factory and 'root.addAccessorySkipRangeCheck(tvAccessory)' in factory
assert 'CATEGORY_TELEVISION = 31' in factory
access=(s/'com/homekit/tvbridge/hap/SonyTelevisionAccessory.kt').read_text()
assert 'backend.sendRemoteKey(key)' in access and 'InputAction.FreeMemory' not in access
assert 'VolumeControlTypeEnum.RELATIVE' in access
universal=r/'app/src/universal/java/com/homekit/tvbridge/universal/TvRemoteAccessibilityService.kt'
assert 'event?.text' not in universal.read_text()
assert 'performGlobalAction(GLOBAL_ACTION_BACK)' in universal.read_text()
print('Static manifest, pairing, local binding and remote command checks passed')
