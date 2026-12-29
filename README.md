# Thrust

Votre Mac, en orbite. Une app de monitoring pour macOS, native et 100 % locale.

- **Barre des menus** : processeur et mémoire en permanence, panneau au clic.
- **Panneau de bureau** : posé sur le fond d'écran, en grand ou en compact.
- **Fenêtre 3D** : on voyage entre le système (les apps en orbite), la puce, la mémoire, le stockage et l'énergie.
- **Actions** : quitter ou forcer à quitter une app, avec confirmation. Les processus système sont protégés.
- **Alertes** : disque presque plein, mémoire saturée, processeur très sollicité, app gourmande, batterie faible.

## Installer

Il faut macOS 14 ou plus récent et Xcode.

```bash
./scripts/build.sh --install   # construit et copie dans /Applications
```

Sans `--install`, l'app est créée dans `dist/`. Elle est signée localement : elle n'est pas faite pour être distribuée telle quelle.

## Utiliser

Ouvrir Thrust affiche la fenêtre ; l'app reste ensuite dans la barre des menus.
Dans la fenêtre : cliquer une planète, glisser pour tourner, pincer pour zoomer, flèches pour changer de monde, Échap pour revenir.

## Vie privée

Aucune connexion réseau, aucun compte, aucune télémétrie. La page de la fenêtre n'a accès qu'aux fichiers embarqués. L'historique, les réglages et l'analyse du disque restent dans `~/Library/Application Support/Thrust`.

L'analyse du disque lit seulement la taille des fichiers. Thrust ne supprime rien.

## Limites

- macOS ne donne qu'une mesure globale du GPU, ni par cœur ni par app.
- Températures, ventilateurs et puissance ne sont pas encore mesurés.
- La mémoire des processus système vient de `ps` : elle compte un peu différemment de celle de vos apps.

## Développer

```bash
swift test                 # tests du moteur
swift run thrust-probe     # mesures dans le terminal
```

| Dossier | Contenu |
|---|---|
| `Sources/ThrustCore` | mesures, processus, analyse du disque, alertes |
| `Sources/Thrust` | barre des menus, panneau, fenêtre |
| `web` | scène 3D et interface de la fenêtre |
| `design` | charte graphique et maquettes |

## Composants tiers

[Three.js](web/vendor/three-LICENSE.txt) (MIT), polices [Fraunces](web/fonts/Fraunces-OFL.txt) et [DM Sans](web/fonts/DMSans-OFL.txt) (SIL OFL).
