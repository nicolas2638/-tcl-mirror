# Télécommande — version iPhone 0.3.0

La télécommande utilise toujours Android TV Remote Service v2 : TLS, association native à six caractères, certificat TV mémorisé. L’association de recopie à quatre chiffres est une fonction distincte du récepteur TCL Mirror 0.2.0.

## Correctifs demandés

**Source** lance `tclmirror://remote/sources` par la commande authentifiée de lancement d’application Android TV (fonction APP_LINK, bit 512, champ protobuf 90). La nouvelle APK ouvre la liste des entrées publiées par Android. Pour HDMI, elle utilise `TvContract.buildChannelUriForPassthroughInput`. Pour le tuner, elle propose les chaînes de l’entrée ; la prise en charge dépend de l’application TV installée. Les erreurs sont affichées. Le menu contextuel du bouton propose la touche Source Android en secours.

**Infos** envoie un appui puis un relâchement de KEYCODE_INFO (165). Dans TCL Mirror TV, cette touche ouvre les informations de recopie. Dans les autres applications, le firmware et l’application déterminent les informations disponibles. Un bouton distinct ouvre les informations de la TV et du récepteur : ce panneau n’est pas présenté comme les informations d’un programme.

**Veille** utilise KEYCODE_POWER (26), plus couramment accepté que SLEEP. L’état `RemoteStart.started` est lu pour éviter d’envoyer un toggle de mise en veille à une TV déjà endormie. Aucun deuxième appui automatique n’est envoyé. Le réveil utilise POWER si l’état en veille est connu, WAKEUP sinon, et nécessite que la TV soit joignable sur le réseau.

## Comportement conservé

Flèches, OK, retour, accueil, volume, lecture, chiffres et chaînes restent présents. Les commandes de compatibilité sont relâchées après 120 ms ; une déconnexion essaie d’émettre les relâchements avant fermeture, pendant un délai borné. Aucune émission ne peut être garantie après une perte réseau.

Les panneaux du helper TV sont des activités de type dialogue pour ne pas fermer le récepteur pendant la consultation. Changer réellement d’entrée, quitter l’app ou mettre la TV en veille peut interrompre la recopie. La fermeture de la connexion télécommande en arrière-plan n’arrête pas directement la capture iPhone.

## Limites à vérifier sur la TV

La présence des boutons ne prouve pas l’acceptation par le firmware TCL. Pas de root, ADB, service d’accessibilité ou privilège administrateur ajouté. La compilation et le test réel sur iPhone/TCL sont deux validations distinctes.
