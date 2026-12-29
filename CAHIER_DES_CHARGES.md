# Cahier des charges : Thrust

## Vision
Une app Mac native qui montre en un coup d'œil la santé de l'ordinateur, assez belle pour rester affichée en permanence.

## Machine de référence
MacBook Pro M4 (10 cœurs CPU, 10 cœurs GPU, 16 Go), macOS 27.3, écran 3440×1440.

## Affichage (les trois niveaux)
1. **Barre des menus** : mini-jauge toujours visible, panneau au clic.
2. **Panneau de bureau** : élément de design posé sur le fond d'écran, actualisé en direct.
3. **Fenêtre détaillée** : graphiques, historique, liste des processus.

## Mesures

| Domaine | Détail | Version |
|---|---|---|
| Processeur | charge totale et par cœur (performance / efficacité) | V1 |
| Mémoire | utilisée, compressée, swap, pression mémoire | V1 |
| Stockage | espace utilisé et libre, lecture/écriture | V1 |
| Graphiques | utilisation et mémoire du GPU | V1 |
| Processus | classement par CPU et mémoire | V1 |
| Réseau, batterie | débit, santé et cycles | V1 |
| Températures, ventilateurs, watts | lecture seule, sans droits administrateur, capteurs non documentés | V2, fait |
| Analyse du stockage | répartition par catégorie, dossiers les plus volumineux | V1 |

## Actions
- Quitter un processus, ou forcer à quitter, toujours avec confirmation.
- Les processus système sont protégés.
- Régler le ventilateur à la main, avec retour en automatique à la fermeture de l'app.

## Alertes
Notifications locales, seuils réglables : disque presque plein, mémoire saturée, processeur saturé durablement.

## Exigences
- 100 % local : aucune connexion réseau, aucun compte, aucune télémétrie.
- Légère en veille (barre des menus et panneau de bureau) : moins de 1 % de CPU et 100 Mo de mémoire. La fenêtre 3D peut consommer davantage quand elle est visible, et se fige quand elle est cachée.
- Sans mot de passe administrateur en V1.
- Swift et SwiftUI, distribution hors App Store.

## Limites connues
- Pas de moyen fiable de mesurer le GPU par application : mesure globale seulement.
- Certaines informations sur les processus système peuvent être inaccessibles sans droits administrateur.
- Le GPU n’a qu’une mesure globale, sans détail par cœur.
- Mesuré en V1 : au repos avec le panneau, 0,9 % de CPU et 21 Mo. Fenêtre ouverte, environ un quart d’un cœur et 300 Mo, processus WebKit compris.

## Design
Direction « Orbites » : voir la [charte graphique](design/CHARTE_GRAPHIQUE.md).

## Dépôt
GitHub privé pour commencer, probablement public ensuite : aucune donnée personnelle dans le dépôt.

## Étapes
1. Cadrage
2. Git et GitHub
3. Maquettes et design
4. Développement
