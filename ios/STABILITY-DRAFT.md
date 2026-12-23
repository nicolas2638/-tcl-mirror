# TCL Mirror — chantier de stabilité après 0.3.1

Cette branche est un **brouillon de code**, pas une IPA livrée ni une version 0.3.2 validée. Aucun changement de récepteur Android TV ni de protocole de sécurité. Le code de vérification est numéroté 0.3.2/build 5, sans prétendre être une livraison finale.

## Changements
- Limite de pression avant encodage : quand la file TCP est occupée au-delà du quart de son budget, ne pas soumettre les nouvelles images brutes. Le son reste indépendant. Les images déjà encodées ne sont jamais supprimées (elles peuvent être nécessaires au décodage H.264). Une saturation grave peut encore arrêter la session.
- Si l’horodatage écran repart en arrière, fermer proprement la session de compression avant d’en créer une nouvelle. Le code existant recrée aussi la session quand les dimensions du pixel buffer changent, et renvoie la configuration H.264.
- Si la capture est autorisée mais ne fournit pas de description vidéo après 12 s, afficher un diagnostic informatif sans arrêter automatiquement le partage. Le message disparaît à l'arrivée du format.

## Vérification requise
1. Compiler en Xcode 27.2 avec les contrôles TVWire et mirror-pairing-checks du workflow existant ; garder l’IPA actuelle jusqu’à validation.
2. Sur iPhone et TV, tester 720p/30 avec son : laisser défiler 90 s, tourner portrait/paysage plusieurs fois, passer à l'accueil et revenir, démarrer/arrêter à deux reprises. Noter le diagnostic s’il y a arrêt.
3. Refaire en 1080p/30 sur réseau local stable. Vérifier son, image, délai et couleurs. Les applications protégées peuvent refuser la capture.
4. Si l’image ralentit sans couper, vérifier la file réseau et la garderie des images clés ; une saturation grave peut toujours fermer la connexion.

## Télécommande native Apple
La télécommande iOS du centre de contrôle nécessite une Apple TV compatible ou une Smart TV AirPlay ajoutée à Maison et affectée à une pièce. Source officielle Apple : https://support.apple.com/fr-fr/108778 . L'application Android TV Remote existante n’enregistre pas automatiquement le téléviseur comme accessoire Maison. Ne pas annoncer une télécommande Apple native sur une TCL 43EPS41 sans vérification de cette compatibilité. Le contrôle Google TV déjà testé constitue une alternative séparée.

Aucun nouvel essai physique n’a été réalisé. Ne pas remplacer un récepteur Android TV fonctionnel avec un APK d’essai.
