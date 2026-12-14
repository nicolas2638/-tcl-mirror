# TCLM2 — association avec quatre chiffres

Les deux applications doivent utiliser TCLM2. L’ancienne IPA et l’ancien récepteur TCLM1 ne sont pas interopérables avec cette version.

## Découverte et code

Le récepteur publie `_tclmirror._tcp.` sur son port TCP attribué par le système, avec les attributs Bonjour `protocol=2` et `version=0.2.0`. L’adresse et le port restent disponibles pour une saisie manuelle.

La TV affiche quatre chiffres ASCII, avec leurs éventuels zéros initiaux. Le code expire après cinq minutes et après une association réussie. Cinq associations échouées déclenchent une pause globale de 30 secondes ; le code est ensuite renouvelé. Les reconnexions et les changements d’adresse source ne réinitialisent pas ce compteur. Le compteur est maintenu pendant l’ouverture de ce récepteur, pas après un redémarrage de l’application.

Le code est un mot de passe temporaire du protocole SRP-6a. Il n’est jamais transmis et ne devient jamais directement une clé AES.

## Authentification SRP-6a

Paramètres fixes : groupe N2048/g=2 de RFC 5054, SHA-256, identité UTF-8 `TCLMirror`, entier non signé big-endian sur 256 octets pour A, B, N, g et S. Salt et nonce ont chacun 16 octets. L’exposant privé du serveur est tiré sur 256 bits avec SecureRandom et n’est utilisé qu’une fois.

L’implémentation Java est alignée sur swift-srp 2.4.1, commit `8dca681a71b1a859c4e0ada43685414d4fc7f77c`, avec `padGeneratorForProof=true`.

- `k = H(PAD(N) || PAD(g))`
- `x = H(salt || H(UTF8("TCLMirror:" + PIN)))`
- `v = g^x mod N`
- `B = (k*v + g^b) mod N`
- `u = H(PAD(A) || PAD(B))`
- Côté TV, `S = (A * v^u)^b mod N`.
- `K = H(PAD(S))`
- `M1 = H((H(PAD(N)) XOR H(PAD(g))) || H(UTF8("TCLMirror")) || salt || PAD(A) || PAD(B) || K)`
- `M2 = H(PAD(A) || M1 || K)`

A nul, A supérieur ou égal à N et u nul sont refusés. La preuve client est comparée en temps constant. La TV ne transmet M2 qu’après vérification de M1.

### Ordre des messages

1. TV → iPhone : ASCII `TCLM2SRP` (8 octets), salt (16), B (256), nonce (16), soit 296 octets.
2. iPhone → TV : A (256), M1 (32), soit 288 octets.
3. TV → iPhone : M2 (32 octets).
4. iPhone → TV : trame AES type 1, séquence 0, timestamp 0, payload = nonce.
5. TV → iPhone : trame AES type 1, séquence 0, timestamp 0, payload = nonce || JSON des capacités.
6. L’iPhone demande alors l’autorisation iOS de partager l’écran.

L’échange complet est borné à 12 secondes côté TV. Après l’association, la lecture est limitée à 15 secondes sans données ; le keepalive de l’iPhone intervient toutes les trois secondes.

Clé AES-256 : HKDF-SHA256, IKM = PAD(S), salt = SHA256(message TV de 296 octets || PAD(A)), info UTF-8 `TCLM2 traffic key`, longueur 32 octets. Les preuves SRP et le transcript authentifient la session avant le partage d’écran.

## Capacités et vidéo

Le JSON de l’accusé chiffré contient :

```json
{"protocol":2,"modes":["720p30","720p60","1080p30","1080p60","2160p30","2160p60"],"maxWidth":3840,"maxHeight":2160,"maxFPS":60}
```

Cette liste est un exemple : seuls les modes effectivement déclarés compatibles par les décodeurs AVC de la TV sont envoyés. Les maxima diminuent si la TV ne propose que 1080p ou 720p. Les modes 4K nécessitent un décodeur matériel identifié. Ces capacités ne garantissent pas le débit du Wi-Fi ni une cadence soutenue.

Lors de chaque configuration vidéo, la TV vérifie également la largeur, la hauteur et la cadence réelles avec `areSizeAndRateSupported`, puis tente de configurer un décodeur approprié. Le plafond de cette version est 3840 × 2160 et 60 images/s. Le ratio de la source est conservé côté iPhone ; un écran portrait reste dans ce cadre. Une erreur de décodeur est renvoyée à l’iPhone avec un message lisible.

## Trames AES

Framing : `uint32 big-endian length | nonce[12] | ciphertext | GCM tag[16]`.

Le nonce de chaque trame est aléatoire sur 96 bits. Le champ length exclut ses propres quatre octets et doit être compris entre 45 octets et 4 MiB. AAD : ASCII `TCLM2-iOS` ou `TCLM2-TV`, suivi du nonce de session de 16 octets. Les directions et les sessions sont séparées.

Texte clair : `uint64 sequence | uint8 type | uint64 pts_microseconds | payload`. Les séquences sont indépendantes par direction et commencent à zéro. Une erreur d’authentification, de taille ou d’ordre ferme la connexion.

| Type | Payload |
| --- | --- |
| 1 | Hello iPhone : nonce16 ; ACK TV : nonce16 + JSON UTF-8 des capacités |
| 2 | u32 largeur, u32 hauteur, u32 fps, u32 taille SPS, SPS Annex-B, u32 taille PPS, PPS Annex-B |
| 3 | Une unité d’accès H.264 en Annex-B, horodatage du sample source |
| 4 | PCM stéréo 48 kHz, 16 bits signés little-endian |
| 5 | Keepalive vide, toutes les trois secondes |
| 6 | TV → iPhone : erreur UTF-8 authentifiée, au plus 4096 octets |

SPS et PPS sont bornés chacun à 4096 octets. Le type 2 inclut désormais fps, après la hauteur. Cette modification fait partie de TCLM2.

Les horodatages audio pilotent l’affichage quand disponibles ; l’horloge locale de rattrapage est conservée. Le flux reste H.264 sans B-frames, avec images clés régulières. Une file réseau saturée arrête le partage avec un message plutôt que d’accumuler un retard illimité.

## Références et vérification

- RFC 5054 : https://www.rfc-editor.org/rfc/rfc5054.html
- Bibliothèque iPhone : https://github.com/adam-fowler/swift-srp/tree/8dca681a71b1a859c4e0ada43685414d4fc7f77c
- Capacités Android : https://developer.android.com/reference/android/media/MediaCodecInfo.VideoCapabilities

`tests/pairing_vectors.json` contient un vecteur synthétique public avec PIN et salt à zéros initiaux. Les tests comparent B, M2 et la clé HKDF Java à un calcul Python indépendant, testent les preuves invalides et le budget de tentatives. Les tests AES-GCM vérifient les deux directions entre Java et Python. Aucun secret de production ne figure dans ces tests.
