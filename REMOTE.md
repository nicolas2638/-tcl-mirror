# TCL Mirror 0.2 — Télécommande Android TV

## État de cette livraison

Modification préparée localement à partir du commit
`6bcf8810bfea543d9abd3bb13aa61bf0759d2b8c` de `nicolas2638/-tcl-mirror`.
Publication GitHub et compilation en attente de l’accord de Nicolas.
Pas encore compilée ni testée sur iPhone/TCL. L’ancien IPA 0.1 ne contient pas la télécommande.

## Fonctionnement prévu

- Deux onglets : Recopie et Télécommande. Le contrôleur de capture reste détenu par la racine de l’interface, même en changeant d’onglet.
- Découverte Bonjour `_androidtvremote2._tcp`, avec saisie manuelle de l’IP en secours.
- Association par les 6 caractères hexadécimaux affichés par Android TV ; distincte du secret de recopie.
- Flèches, OK, Retour, Accueil, Menu, volume, sourdine, lecture/pause, avance/recul, chiffres, chaînes, Source, Guide, Infos, Réglages, veille/réveil.
- Une touche transmet un appui court complet : pas de touche maintenue après une coupure réseau.
- Connexion directe au service système Android TV Remote v2 : TLS sur 6467 pour l’association, 6466 pour les commandes. Pas d’ADB, de root ou d’application Android supplémentaire pour la télécommande.
- L’APK TCL Mirror existante reste nécessaire pour la recopie écran/son.

## Première utilisation après compilation et signature

1. Allumer la TV, connecter iPhone et TV au même réseau local.
2. Ouvrir Télécommande, choisir la TV ou saisir son adresse IP.
3. Appuyer sur « Associer avec un code TV », puis saisir le code affiché par la TV.
4. Aux utilisations suivantes, « Connecter » réutilise l’identité et le certificat mémorisés.
5. Si le service n’est pas accessible, vérifier Android TV Remote Service dans les applications système et ses mises à jour. Cette version ne prend pas en charge l’ancien protocole v1.

## Sécurité et limites

L’application génère sa propre identité RSA 2048 et un certificat client auto-signé dans le trousseau de l’iPhone. Aucun secret privé commun aux utilisateurs n’est inclus dans le projet ou l’IPA. Le code TV authentifie les clés publiques client et serveur. Le certificat serveur est mémorisé seulement après confirmation de l’association ; une connexion suivante doit présenter le même certificat. Un changement impose une nouvelle association explicite. Les empreintes et la clé sont stockées localement dans le trousseau, sans synchronisation iCloud.

Les connexions et lectures réseau sont bornées et expirent ; le décodeur accepte les trames fragmentées et regroupées. La télécommande ferme sa connexion quand l’application passe en arrière-plan, sans arrêter le contrôleur de recopie. Au retour, utiliser Connecter.

Les boutons disponibles ne garantissent pas que le firmware accepte chaque commande : Source, Guide, chiffres/chaînes et Réglages doivent être essayés sur la TCL. Le réveil exige que la TV reste joignable en veille ; pas de Wake-on-LAN ni d’infrarouge dans cette version. Accueil, Retour et Source peuvent quitter le récepteur TCL Mirror et interrompre l’affichage de la recopie sur la TV. La mise en veille demande confirmation dans l’interface.

## Préservation de la recopie

`CaptureController.swift`, `Transport.swift`, `VideoEncoder.swift` et `AudioEncoder.swift` sont conservés à l’identique du commit de base. Les options 720p/1080p, 30/60 images/s cibles et audio restent présentes. Seule la propriété du contrôleur SwiftUI remonte à la vue racine pour conserver sa durée de vie entre les onglets.

## Validation

- Analyse syntaxique Swift avec tree-sitter et validation des fichiers plist/YAML, sans compiler.
- Vérification que chaque nouvelle source figure dans le projet Xcode.
- Comparaison byte à byte des quatre fichiers de capture/transport/encodage avec GitHub.
- Tests de protocole ajoutés dans `ios/Tests/TVWireChecks.swift` : vecteurs fixes, limites varint, fragmentation à chaque position, plusieurs messages dans un seul paquet, données invalides et tailles excessives. Ils sont prévus dans le workflow avant la compilation iPhone, mais ne sont pas exécutés avant autorisation.
- À valider après autorisation : compilation Xcode, signature gratuite, accès au trousseau iOS, découverte/association réelle, contrôle de la TV, recopie et audio avec changements d’onglet.

## Références de protocole

Implémentation Swift indépendante d’un sous-ensemble des protocoles publiés dans :
- https://github.com/tronikos/androidtvremote2/blob/main/src/androidtvremote2/polo.proto
- https://github.com/tronikos/androidtvremote2/blob/main/src/androidtvremote2/remotemessage.proto
- https://github.com/tronikos/androidtvremote2/blob/main/src/androidtvremote2/pairing.py
- https://github.com/tronikos/androidtvremote2/blob/main/src/androidtvremote2/remote.py

Aucune bibliothèque tierce ajoutée. Xcode et le runner existants restent inchangés. Le numéro de version passe à 0.2.0 (build 2).
