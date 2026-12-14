# TCL Mirror — iPhone et Android TV

## Versions compilées le 14 décembre 2026

Versions à utiliser ensemble : **iPhone 0.3.0 (build 3)** et **Android TV 0.2.0 (code 3)**.
Les deux applications ont été compilées avec succès. L’APK livrée est signée avec la clé de l’original 0.1.1 ; l’IPA reste à signer pour l’iPhone. Les essais sur une TV et un iPhone physiques n’ont pas été réalisés.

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

## Compilation

- iPhone : workflow `build-ios.yml`, runner standard `xcode-27`, Xcode 27.2, arm64, sans signature ; contrôles de protocole et de SRP avant compilation.
- Android : workflow `build-android.yml`, runner standard `ubuntu-24.04`, Android SDK 35/build-tools 35.0.0, contrôles Java avant création de l’APK non signée.
- La signature Android doit être faite avec l’identité privée déjà conservée, hors du dépôt et hors des runners publics. Le fichier `apksigner.jar` du SDK est joint à l’artefact de compilation pour cette étape locale.
- Aucun compte Apple, mot de passe, certificat ou secret utilisateur ne doit entrer dans ce dépôt public.
- Les workflows se déclenchent sur les changements pertinents publiés sur `main`, ou manuellement. La publication et les compilations décrites ici ont reçu l’accord de l’utilisateur.

L’IPA doit ensuite être signée pour l’iPhone, par exemple dans Sideloadly avec le compte Apple de l’utilisateur. Une compilation réussie ne valide pas à elle seule le comportement sur une TCL réelle.

## Validation

Les contrôles Java du récepteur, les contrôles Swift de trames Android TV et les **37 contrôles Swift d’association** ont réussi, notamment les vecteurs indépendants, les zéros initiaux, l’accord de clé et le rejet des entrées invalides. La compilation iPhone emploie un schéma Xcode partagé et un dossier Derived Data commun aux dépendances Swift.

- Android : [compilation réussie](https://github.com/nicolas2638/-tcl-mirror/actions/runs/49384016970), commit `2f2a2a4a178ae430a7d91153b3b7082ce16092d6`.
- iPhone : [compilation réussie](https://github.com/nicolas2638/-tcl-mirror/actions/runs/49387976451), commit `02643889ec0a88988d226f8d6765cc71b63ba9f1`.
- Les empreintes des archives téléchargées correspondent aux digests GitHub et aux manifestes de compilation. L’APK finale passe la vérification des signatures v2 et v3.
- L’IPA passe les contrôles ZIP/CRC, version et Mach-O : arm64 pour iPhone physique, iOS 27.0 minimum, SDK 27.2. Aucune signature ni aucun profil de provisioning n’est embarqué ; les licences des dépendances sont présentes.

| Fichier livré | SHA-256 |
| --- | --- |
| `TCL-Mirror-TV-0.2.0.apk` | `2c47f538ecde5df00ca19788c2375ffe0dd2ca433362227c0a156da0a69ea953` |
| `TCL-Mirror-iPhone-0.3.0-unsigned.ipa` | `872fa96d40fc44a581e4d6399eacce9dc5e0734f14e74e72a18dd3dfcc85f2bd` |

L’APK peut mettre à jour l’original 0.1.1 directement. La copie précédemment nommée `TCL-Mirror-TV-0.1.1(1).apk` utilise une autre signature : si elle est installée et que la mise à jour est refusée, désinstaller l’ancienne application TCL Mirror avant d’installer la nouvelle.

Les boutons Source/Infos, la veille, le débit réel et la stabilité de la recopie doivent encore être essayés sur le firmware TCL et l’iPhone utilisés. La disponibilité d’un mode annoncé par le décodeur ne garantit pas sa fluidité sur le réseau ni la fréquence de la dalle.

## Sources de protocole et API

- https://www.rfc-editor.org/rfc/rfc5054.html
- https://github.com/adam-fowler/swift-srp
- https://github.com/tronikos/androidtvremote2
- https://developer.android.com/reference/android/view/KeyEvent
- https://developer.android.com/reference/android/media/tv/TvInputInfo
- https://developer.android.com/reference/android/media/MediaCodecInfo.VideoCapabilities
- https://developer.apple.com/documentation/screencapturekit/sccontentfilter/pointpixelscale
