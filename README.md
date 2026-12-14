# TCL Mirror — iPhone et Android TV

## Modification préparée le 14 décembre 2026

Versions à utiliser ensemble : **iPhone 0.3.0 (build 3)** et **Android TV 0.2.0 (code 3)**.
La préparation locale est faite. La compilation des applications et les essais sur les appareils ne sont pas encore validés pour cette révision.

### Changements

- Association de la recopie avec **4 chiffres**, zéros initiaux conservés. Le code est affiché par la TV ; il est distinct du code Android TV de la télécommande.
- Authentification SRP-6a, bibliothèque Swift SRP épinglée à `8dca681a71b1a859c4e0ada43685414d4fc7f77c`. Le PIN ne devient pas la clé vidéo. Clé de trafic AES-GCM de 256 bits, dérivée du secret de session, messages et capacités authentifiés.
- Découverte de la TV et actualisation de son port après un redémarrage. Erreurs de version, de code, de réseau et de décodeur affichées sur l’iPhone.
- Source : sélecteur d’entrées fourni par l’APK TV ; touche Android disponible en secours dans le menu du bouton Source.
- Infos : appui et relâchement Android, panneau d’informations de recopie dans TCL Mirror et panneau TV distinct. Les autres applications restent responsables de leurs informations de programme.
- Veille : touche POWER, prise en compte de l’état communiqué par la TV, sans deuxième envoi automatique qui pourrait la réveiller.
- Option **jusqu’à 4K à 30/60 images/s cibles**, uniquement parmi les modes annoncés par le décodeur TV. Repli annoncé vers 4K30, puis HD si nécessaire. Pas de mode 120 images/s non validé.
- Résolution de capture préservée sans agrandissement artificiel. Dimensions réelles indiquées ; une définition source inférieure à 4K ne devient pas une image 4K native.

Les deux nouvelles applications sont nécessaires pour la recopie : le protocole v2 n’est pas compatible avec l’ancien couple de versions. La télécommande système reste séparée de la recopie.

## Compilation proposée

- iPhone : workflow `build-ios.yml`, runner standard `xcode-27`, Xcode 27.2, arm64, sans signature ; contrôles de protocole et de SRP avant compilation.
- Android : workflow `build-android.yml`, runner standard `ubuntu-24.04`, Android SDK 35/build-tools 35.0.0, contrôles Java avant création de l’APK non signée.
- La signature Android doit être faite avec l’identité privée déjà conservée, hors du dépôt et hors des runners publics. Le fichier `apksigner.jar` du SDK est joint à l’artefact de compilation pour cette étape locale.
- Aucun compte Apple, mot de passe, certificat ou secret utilisateur ne doit entrer dans ce dépôt public.
- Les workflows se déclenchent sur les changements pertinents publiés sur `main`, ou manuellement. Leur lancement attend l’accord demandé par l’utilisateur.

L’IPA doit ensuite être signée pour l’iPhone, par exemple dans Sideloadly avec le compte Apple de l’utilisateur. Une compilation réussie ne valide pas à elle seule le comportement sur une TCL réelle.

## Validation

Analyse syntaxique Swift et cohérence du projet Xcode, contrôles indépendants Java/Python du protocole SRP/AES et du remplissage des entiers. Les contrôles Swift et la compilation complète nécessitent les SDK du runner. Les boutons Source/Infos et la veille doivent être essayés sur le firmware TCL utilisé.

## Sources de protocole et API

- https://www.rfc-editor.org/rfc/rfc5054.html
- https://github.com/adam-fowler/swift-srp
- https://github.com/tronikos/androidtvremote2
- https://developer.android.com/reference/android/view/KeyEvent
- https://developer.android.com/reference/android/media/tv/TvInputInfo
- https://developer.android.com/reference/android/media/MediaCodecInfo.VideoCapabilities
- https://developer.apple.com/documentation/screencapturekit/sccontentfilter/pointpixelscale
