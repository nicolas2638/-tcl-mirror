# TCL Mirror — compilation iPhone sur GitHub Actions

Ce dossier contient uniquement les sources iPhone du prototype TCL Mirror et le workflow de compilation. Aucun compte Apple, certificat, clé d’association, donnée personnelle ni secret n’y est inclus.

**État : prêt à soumettre au compilateur, pas encore compilé.** Les éventuelles erreurs de compilation devront être corrigées à partir des journaux Xcode. L’application doit ensuite être signée et testée sur les appareils.

## Compilation proposée

- Dépôt neuf `tcl-mirror` sur le compte GitHub de l’utilisateur.
- Visibilité publique uniquement après son accord : n’importe qui pourra lire et copier le code.
- Runner GitHub standard `xcode-27` (Apple Silicon), Xcode 27.2. Aucun runner payant `xlarge`.
- Un job plafonné à 20 minutes, déclenché par la mise en ligne du code sur `main` ou manuellement.
- Compilation arm64 pour un iPhone réel, sans signature et sans compte Apple.
- Résultat attendu : `TCL-Mirror-unsigned.ipa` accompagné de son SHA-256. Les fichiers de résultat et journaux sont conservés un jour.

Les runners standard des dépôts publics sont gratuits. Les dépôts privés consomment le quota du compte et peuvent être facturés s’il est dépassé ; ce workflow n’autorise ni achat ni activation de paiement. Les quotas de stockage GitHub restent applicables aux résultats.

## Installation ultérieure

Le fichier IPA compilé n’est pas directement installable en le touchant sur l’iPhone. Il doit être signé avec un profil Apple valide pour l’appareil, via une méthode de développement ou de distribution autorisée. Cette étape est distincte de la compilation gratuite. Ne pas mettre d’identifiants Apple ni de certificat privé dans ce dépôt public.

Le récepteur Android TV fourni séparément reste nécessaire. La fluidité, la capture audio, le fonctionnement en arrière-plan et la compatibilité TCL ne sont pas prouvés par une compilation réussie.

## Références vérifiées le 12 décembre 2026

- https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md
- https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/choose-the-runner-for-a-job
- https://docs.github.com/en/billing/concepts/product-billing/github-actions
