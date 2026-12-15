# TCL Mirror AirPlay 1.1.0

Adaptation pour Android TV de jqssun/android-airplay-server (GPL v3), révision a46cca0a6a1274e9e33c0e750f0f1c1eb1d881ea, avec UxPlay. Cette variante indépendante n’est pas un produit Apple ou TCL. Pour reconstruire, utiliser le workflow build-native-airplay.yml sur une copie de travail propre. Le script de préparation emploie les fichiers adjacents. La signature de distribution reste hors du dépôt.

* Identifiant local.tclmirror.airplay, version Android 2. Les profils 720p30, 900p45 et 1080p60 annoncent un maximum. Le profil intermédiaire réduit la cadence si le décodeur ne la déclare pas. Les couleurs sont réglables dans l’application.
* Le service de premier plan réannonce le récepteur après le retour du réseau et à la sortie de veille. L’ouverture automatique à la réception d’un flux dépend de la permission de superposition et du système. Arrêter coupe le serveur. Le démarrage à froid reste optionnel.
* Télécommande bêta facultative sur réseau privé. Activer dans Réglages, ajouter TCL Mirror à Maison avec le code affiché et choisir une pièce. L’accessoire local HAP utilise les primitives de Bouncy Castle 1.83 et possède sa propre identité par installation. Aucune certification ni garantie de prise en charge par une version donnée d’iOS.
* Pour les commandes système, utiliser ensuite Associer Android TV. Le formulaire HTTP local s’ouvre uniquement sur demande, pendant au plus 3 minutes, sur le réseau privé de la TV. Entrer uniquement le code Android TV à six caractères depuis Safari. Le service Android TV Remote v2 doit accepter une association sur la TV. Aucun mot de passe Apple. Sans cette étape, commandes limitées (TCL Mirror, volume et médias selon le système).
* Pour supprimer les accès, utiliser Oublier les associations et supprimer aussi l’accessoire de Maison. La télécommande n’exige aucun service d’accessibilité. La recopie AirPlay indépendante conserve son réglage de PIN, désactivé par défaut. Activer le PIN sur les réseaux partagés.

Sources de référence des protocoles
- https://github.com/homebridge/HAP-NodeJS
- https://github.com/Jc2k/aiohomekit
- https://github.com/tronikos/androidtvremote2
- https://www.bouncycastle.org/about/license/
