# Charte graphique de Thrust

Direction retenue : **Orbites**. Le Mac est un système que l'on explore.

Maquettes de référence :
- `systeme/systeme.html` : fenêtre principale, navigation 3D et transitions.
- `orbites/orbites.html` : alertes, barre des menus, panneau de bureau, liste des processus.

Les autres fichiers de ce dossier sont des explorations écartées.

## Couleurs

| Rôle | Clair | Sombre |
|---|---|---|
| Fond | `#E9DFD1` | `#120C0A` |
| Halo du fond | `#E2875A`, `#D9B98F`, `#F2C9A8` | `#8A3519`, `#4A2618`, `#2B1A2E` |
| Encre | `#2B1F18` | `#F5E9DC` |
| Encre secondaire | encre à 60 % | encre à 58 % |
| Accent | `#C4532D` | `#EF7A4C` |
| Texte sur accent | `#FFF6EE` | `#230E05` |
| Surface pleine | `#F6EEE3` | `#24160F` |

Couleurs de données : `#C4532D`, `#D8A066`, `#9B7A55`, `#B8432A`, `#6D5646`, `#E8D3B4`.
Charge d'un cœur : `#EAD9BD` (repos), `#E0893F` (actif), `#B92F18` (à fond).

La couleur ne porte jamais seule une information : une valeur ou un libellé l'accompagne.

## Typographie
- **Fraunces** (300) : titres et grands chiffres.
- **DM Sans** (300 à 600) : texte, boutons, libellés.
- Chiffres tabulaires pour les valeurs qui changent.

Les deux polices seront embarquées dans l'app : aucun chargement depuis le réseau.

## Surfaces
- Verre : dégradé blanc translucide, bord fin, reflet en haut, ombre douce. Pas de flou d’arrière-plan dans l’app : au-dessus de la 3D, il coûtait trop de processeur.
- Rayon : 28 px pour les cartes, pilule pour les boutons et la navigation.
- Grain en superposition sur toute la fenêtre.

## Les mondes

| Monde | Représentation | Ce que la forme dit |
|---|---|---|
| Système | planètes autour du Mac | taille = mémoire de l'app |
| App | planète et satellites | satellites = processus |
| Puce | colonnes sur un circuit | hauteur et couleur = charge du cœur |
| Mémoire | réservoir de verre | niveau = mémoire occupée |
| Stockage | ville de briques | 1 brique = 1 Go |
| Énergie | capsule | niveau = batterie |

## Mouvement
- Vol de caméra entre les mondes : 1,7 s, accélération et freinage doux.
- Arrivée : le texte puis les cartes apparaissent en décalé, les données se construisent (remplissage, chute des briques, montée des colonnes).
- Navigation : clic, glisser pour tourner, pincer pour zoomer, flèches, Échap.
- « Réduire les animations » de macOS : transitions instantanées.
- Fenêtre cachée : tout est figé.
- 60 images par seconde pour ce qui bouge vite (vol de caméra, rotation, turbine), 15 quand la scène est calme.
