# TCL Remote Test 0.1.0 (Android TV 9+, independent of TCL Mirror)
MIT upstream: https://github.com/rvcool5/native-tv-remote-android-tv-homekit-support
Pinned v1.0.3 commit ae13773e2c3ffb7f4047404917615026a38011c9; upstream LICENSE retained.
Apply secure-tcl.patch before building. Unique package be.nico.tclremote.
One private IPv4 LAN HAP television accessory with random HomeKit credentials, standard authenticated pairing, no background web requests, no APK updater, no remote process killing, no cloud or account. Pairing code is displayed on the TV rather than protocol logs or notifications. Android accessibility permission is explicit, for moving focus/click/back/home, not capturing or transmitting text. Disable accessibility or uninstall the test app to stop. Android 9 minimum.
No official Apple certification, no physical test. Not an AirPlay receiver. Remote wake from deep standby, HDMI switching and navigation in all apps are not guaranteed. The TV can suspend the service while asleep. No root, no ADB network exposure or modification of installed TCL Mirror.
## Test sur TCL
1. Installer l'APK sur la télévision, pas sur l'iPhone. Garder l'ancien APK TCL Mirror.
2. Ouvrir TCL Remote Test, vérifier l'état RUNNING ; relier les deux appareils au même Wi-Fi privé.
3. Dans Maison (+), ajouter l'accessoire avec le QR/code affiché sur la télé, pas dans un chat. Il s’agit d’un accessoire de test non certifié. Attribuer une pièce.
4. Centre de contrôle iPhone > Télécommande Apple TV > sélectionner la télé. Tester le volume, puis autoriser Accessibilité sur la TV si souhaité pour les flèches/OK/retour/accueil.
5. Pour couper : désactiver le service d'accessibilité, retirer l'accessoire dans Maison et désinstaller uniquement TCL Remote Test. Ne pas changer les réglages de sécurité du réseau.
