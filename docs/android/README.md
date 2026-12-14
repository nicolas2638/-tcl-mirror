# TCL Mirror TV 0.2.0

Récepteur Android TV avec association par quatre chiffres, négociation des capacités H.264, messages d’erreur vers l’iPhone et commandes Source/Infos dans le récepteur.

## État

Les sources sont préparées. Les tests locaux de SRP, de chiffrement, de limitation des tentatives et d’horloge ont réussi. L’APK 0.2.0 n’a pas encore été compilé dans cet environnement : le SDK Android 35 et build-tools 35.0.0 ne sont pas disponibles ici. Aucun test sur TV physique n’a été réalisé. Le fichier BUILD-VERIFICATION.json décrit cet état ; il ne reprend pas les empreintes de l’ancien APK.

## Utilisation après compilation

Installer le nouvel APK et la nouvelle IPA utilisant TCLM2. L’ancienne IPA à code de 32 caractères reste incompatible. Ouvrir le récepteur TV, choisir la TV dans Recopie sur l’iPhone, saisir les quatre chiffres puis autoriser le partage iOS. Le code conserve ses zéros initiaux, expire après cinq minutes et est renouvelé après une session.

La TV annonce uniquement les modes déclarés par ses décodeurs. La 4K à 60 images/s dépend du décodeur, de la capture iPhone et du réseau. Cette version est plafonnée à 60 images/s. Le récepteur valide aussi la résolution et la cadence réelles avant de démarrer le décodeur.

La touche Infos affiche les informations de la TV et de la recopie lorsque TCL Mirror reçoit cette touche. Le raccourci Source ouvre le choix des entrées publié par Android TV. Le firmware peut limiter l’accès à certaines entrées ; l’écran fournit alors l’accès aux réglages disponibles.

## Compilation et signature

Le script `tests/build_android.py` utilise JDK 17+ et les outils officiels Android SDK 35/build-tools 35.0.0. ANDROID_HOME (ou ANDROID_SDK_ROOT) indique le SDK ; JAVA_HOME est facultatif si Java est déjà accessible.

### Compilation sans clé, adaptée à GitHub Actions

```sh
python3 tests/build_android.py --unsigned
```

Résultats : `output/TCL-Mirror-TV-0.2.0-unsigned.apk`, `output/apksigner.jar` et `output/build-summary.json`. Ce mode ne lit ni ne crée de clé ou de mot de passe. L’APK doit ensuite être signé localement avec la clé existante avant installation.

### Compilation et signature locales

Définir TCLMIRROR_KEYSTORE et TCLMIRROR_STOREPASS_FILE vers le PKCS12 existant et son fichier de mot de passe privé, hors du dossier source, puis lancer le même script sans `--unsigned`. Résultat : `output/TCL-Mirror-TV-0.2.0.apk`. Le script vérifie la signature et l’alignement. Une clé manquante arrête le processus ; aucune clé de remplacement n’est générée silencieusement.

La clé conservée de la version 0.1.1 est nécessaire pour installer cette mise à jour par-dessus la 0.1.1. La version 0.1.0 utilisait une ancienne clé différente. Ne pas ajouter de clé ni de mot de passe au dépôt GitHub.

## Tests sans Android SDK

```sh
python3 tests/test_protocol.py
```

Ces tests utilisent Java et le paquet Python cryptography : 122 vérifications SRP/limitation des tentatives, 9 vérifications Java du flux AES-GCM et la vérification indépendante de la réponse Java côté Python. Le test PresentationClockTest conserve ses 35 vérifications. Ils valident des propriétés du protocole, pas le décodage réel sur la TCL.

Le numéro de version Android est 0.2.0, code 3, application local.tclmirror, Android minimum API 26. Les sources Gradle et le script de compilation utilisent ces mêmes valeurs. Voir PROTOCOL.md pour TCLM2.
