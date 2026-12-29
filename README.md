# Thrust

Votre Mac, en orbite. Une app de monitoring pour macOS, native et 100 % locale.

C'est un projet personnel, partagé tel quel.

- **Barre des menus** : processeur et mémoire en permanence, panneau au clic.
- **Panneau de bureau** : posé sur le fond d'écran, en grand ou en compact.
- **Fenêtre 3D** : on voyage entre le système (les apps en orbite), la puce, la mémoire, le stockage, l'énergie et la thermique (températures, ventilateur, puissance).
- **Actions** : quitter ou forcer à quitter une app, avec confirmation. Les processus système sont protégés.
- **Alertes** : disque presque plein, mémoire saturée, processeur très sollicité, app gourmande, batterie faible, Mac trop chaud.

## Installer

### Ce qu'il faut

- un Mac sous macOS 14 ou plus récent (le verre « Liquid Glass » demande macOS 26) ;
- **Xcode 26 ou plus récent**, gratuit sur l'App Store. Ouvrez-le une première fois pour qu'il termine son installation.

### Étapes

1. Ouvrez l'app **Terminal**.
2. Récupérez le code :

   ```bash
   git clone https://github.com/JustJ3527/Thrust.git
   cd Thrust
   ```

3. Construisez et installez :

   ```bash
   ./scripts/build.sh --install
   ```

   La première construction prend une à deux minutes. L'app est copiée dans `/Applications`.

4. Ouvrez **Thrust** depuis Applications ou avec Spotlight (`⌘ Espace`).

Sans `--install`, l'app est seulement créée dans `dist/`.

### Au premier lancement

- macOS propose d'autoriser les **notifications** : elles servent aux alertes.
- « Analyser le disque » peut demander l'accès à Documents, Bureau, Téléchargements ou Photos. Vous pouvez refuser, ces dossiers ne seront pas comptés.
- Pour lancer Thrust avec le Mac : **Réglages → Ouvrir au démarrage**.

### Mettre à jour

```bash
git pull && ./scripts/build.sh --install
```

### Désinstaller

Retirez l'assistant ventilateur et désactivez « Ouvrir au démarrage » dans les réglages, quittez Thrust, puis supprimez `/Applications/Thrust.app`. Pour effacer aussi l'historique et les réglages :

```bash
rm -rf ~/Library/Application\ Support/Thrust
defaults delete fr.thrust.app
```

### En cas de souci

- **`xcode-select` ou `swift` introuvable** : lancez `sudo xcode-select -s /Applications/Xcode.app`.
- **macOS refuse d'ouvrir une app copiée depuis un autre Mac** : la signature est locale. Construisez l'app sur le Mac qui l'utilise.

## Utiliser

Ouvrir Thrust affiche la fenêtre. La fermer (croix rouge ou `⌘W`) retire l'icône du Dock ; Thrust reste dans la barre des menus. `⌘Q` ou « Quitter Thrust » l'arrête complètement.

### Ventilateurs

Dans **Thermique**, passez de **Auto** à **Manuel**. La première fois, macOS demande votre mot de passe administrateur pour installer un assistant ; il ne sera plus demandé ensuite (sauf si une mise à jour de Thrust change l'assistant).

L'assistant est placé dans `/Library/PrivilegedHelperTools`, ne démarre que lorsque Thrust s'en sert et n'accepte que votre compte. Tout programme lancé sous votre compte pourrait toutefois lui parler, dans les mêmes limites que Thrust. Pour le retirer : **Réglages → Retirer l'assistant ventilateur**.

La vitesse reste entre le minimum et le maximum du ventilateur. Il revient en automatique quand vous choisissez « Auto », quand Thrust se ferme ou plante, ou si le processeur atteint 95 °C. Une vitesse basse refroidit moins que le mode automatique sous forte charge.

Dans la fenêtre : cliquer une planète, glisser pour tourner, pincer pour zoomer, flèches pour changer de monde, Échap pour revenir.

## Vie privée

Aucune connexion réseau, aucun compte, aucune télémétrie. La page de la fenêtre n'a accès qu'aux fichiers embarqués. L'historique, les réglages et l'analyse du disque restent dans `~/Library/Application Support/Thrust`.

L'analyse du disque lit seulement la taille des fichiers. Thrust ne supprime rien.

## Limites

- macOS ne donne qu'une mesure globale du GPU, ni par cœur ni par app.
- Températures, ventilateurs et puissance viennent de capteurs qu'Apple ne documente pas : les valeurs sont indicatives et peuvent disparaître avec une mise à jour de macOS. Les capteurs ont été vérifiés sur M4 ; sur une autre puce, Thrust prend ceux de la même famille.
- La puissance du processeur seul n'est pas affichée : macOS ne la donne pas sans droits administrateur.
- Le réglage manuel des ventilateurs (voir ci-dessous) utilise une séquence non documentée : une mise à jour de macOS peut le casser.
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
| `Sources/thrust-fan` | assistant administrateur installé à la demande |
| `web` | scène 3D et interface de la fenêtre |
| `design` | charte graphique et maquettes |

## Composants tiers

[Three.js](web/vendor/three-LICENSE.txt) (MIT), polices [Fraunces](web/fonts/Fraunces-OFL.txt) et [DM Sans](web/fonts/DMSans-OFL.txt) (SIL OFL).
