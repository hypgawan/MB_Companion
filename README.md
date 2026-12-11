# MB_Companion

Addon **World of Warcraft 3.3.5a** (Wrath of the Lich King) pour piloter ses **bots Playerbots** depuis une seule fenêtre : groupe, artisanat, inventaire, banque, échange et équipement.

C'est un **compagnon de [MultiBot Chatless](https://github.com/Wishmaster117/MultiBot-Chatless)** : il s'appuie sur le bridge serveur [mod-multibot-bridge](https://github.com/Wishmaster117/mod-multibot-bridge) et **ne modifie jamais MultiBot**.

> **English in short** — WoW 3.3.5a addon, companion of MultiBot Chatless (AzerothCore + mod-playerbots). One window to manage your bots: group, crafting, inventory, bank, guild bank, trade and equipment, with sound effects. Needs MultiBot Chatless on the client and mod-multibot-bridge on the server. UI languages: English, French, German, Spanish.

*Anciennement « MBCrafter » : le projet ne se limite plus à l'artisanat.*

---

## Fonctionnalités

**Groupe**
- Liste des **bots uniquement** du groupe (les joueurs humains sont écartés après vérification auprès du bridge).
- Cartes détaillées pour un groupe de 5, liste compacte pour un raid (`/mbc layout`).
- Argent et occupation des sacs de chaque bot.

**Artisanat**
- Métiers du bot, niveau de compétence, recettes colorées par difficulté, recherche.
- Filtres par difficulté, rareté, sous-catégorie et emplacement ; catégories repliables.
- **Fabrication multiple** en séquence, avec arrêt possible.
- **Achat des composants manquants** (même requête que le bouton d'achat de MultiBot).

**Inventaire**
- Sacs du bot en grille unique ou séparés, barre des sacs, glisser-déposer pour déplacer, fusionner ou échanger des objets.
- Échange de sacs depuis la barre des sacs.
- Actions : **utiliser**, **jeter** (avec confirmation), **ouvrir** les objets, **vendre tout**.
- **Banque** et **banque de guilde** : déposer, retirer, retirer vers une case choisie (Maj : choisir la quantité).
- **Échange avec le bot** : l'addon lance l'échange, reflète la fenêtre d'échange, permet d'ajouter et de retirer des objets.
- Volets banque / banque de guilde / échange choisis par des onglets à icône sous le volet de droite.

**Équipement**
- Fenêtre type fiche de personnage, à gauche de la fenêtre principale, avec le **modèle 3D** du bot.
- **Équiper** par glisser-déposer ou clic droit depuis l'inventaire ; **retirer** par clic droit ou glisser vers les sacs.
- Case **munitions** à droite de l'arme à distance.

**Confort**
- Bouton flottant déplaçable (clic gauche : ouvrir/fermer, glisser : déplacer, clic droit : verrouiller).
- Bouton **« vendre tout » pour tout le groupe** à côté du bouton flottant.
- **Effets sonores** sur les interactions (désactivables).
- Interface en **anglais, français, allemand et espagnol** (selon la langue du client).

---

## Prérequis

- Client **WoW 3.3.5a** (Interface 30300).
- Serveur **AzerothCore** avec **mod-playerbots**.
- Côté serveur : **[mod-multibot-bridge](https://github.com/Wishmaster117/mod-multibot-bridge)**.
- Côté client : **[MultiBot Chatless](https://github.com/Wishmaster117/MultiBot-Chatless)** installé et activé (dépendance déclarée dans le `.toc`).

Certaines fonctions dépendent des capacités annoncées par le bridge (inventaire exact, équiper / déséquiper, vente groupée, ouverture, échange). Quand une capacité manque, l'addon l'indique au lieu d'échouer en silence.

---

## Installation

1. Télécharger ce dépôt (**Code → Download ZIP**) ou le cloner.
2. Copier le dossier **`MB_Companion`** dans `World of Warcraft/Interface/AddOns/`.
3. Vérifier que MultiBot est présent dans le même dossier `AddOns`, puis lancer le jeu.

Le dossier doit s'appeler exactement `MB_Companion` (il contient `MB_Companion.toc`).

### Venir de MBCrafter

1. Supprimer l'ancien dossier `Interface/AddOns/MBCrafter`.
2. *(Optionnel, pour garder la position du bouton et vos réglages)* jeu fermé, renommer
   `WTF/Account/<COMPTE>/SavedVariables/MBCrafter.lua` en `MB_Companion.lua`.
   Les réglages sont repris une seule fois, au premier lancement, si aucun réglage `MB_Companion` n'existe encore.

---

## Utilisation

Ouvrir la fenêtre avec le **bouton flottant** ou la commande `/mbc`.

| Commande | Effet |
|---|---|
| `/mbc` (ou `/mbcompanion`, ancien `/mbcraft`) | Ouvrir / fermer la fenêtre |
| `/mbc button` | Afficher / masquer le bouton flottant |
| `/mbc reset` | Réinitialiser les positions et les réglages |
| `/mbc layout auto\|party\|raid` | Forcer la présentation du groupe |
| `/mbc unverified on\|off` | Afficher ou non les membres dont la nature (bot / humain) n'est pas encore vérifiée |
| `/mbc sound on\|off` | Activer / couper les effets sonores |
| `/mbc sound test` | Jouer chaque son avec son nom dans le chat |
| `/mbc equip` | Diagnostic : ce que le client reçoit pour l'équipement du bot sélectionné |

Les onglets de la fenêtre (à droite) : **Groupe**, **Artisanat**, **Inventaire**. L'onglet **Équipement** (petit onglet sous le coin bas-gauche) n'apparaît que sur la page Inventaire.

---

## Limites connues

- **Lecture de l'équipement par inspection** : le bot doit être dans le groupe et à portée d'inspection. Hors de portée, la fenêtre affiche le dernier équipement lu. Le bridge ne fournit pas de liste de l'équipement porté.
- **Emplacement choisi par le serveur** : équiper une bague, un bijou ou une arme à une main laisse le serveur choisir l'emplacement ; on ne peut pas viser « bague 2 ».
- **Munitions** : le bridge ne sait pas les équiper. L'addon envoie au bot la commande playerbots `e <lien>` par chuchotement (la réponse du bot et l'écho sont masqués quelques secondes). Le client ne peut pas lire les munitions d'un bot : la case affiche les dernières munitions envoyées depuis l'addon.
- **Équiper depuis la banque** : pas encore disponible (il faut d'abord retirer l'objet).
- **Objets à statistiques aléatoires** (suffixe « du Singe », sacoches de donjon…) : leurs statistiques ne s'affichent que si le client les reçoit. Dans les sacs et en banque, les infobulles se font à partir de l'identifiant de l'objet seul et n'affichent pas le suffixe. `/mbc equip` aide à diagnostiquer.
- **Pas de scission de pile** : limite du bridge. Les retraits de banque se font par piles entières.
- **Banque** : le serveur renvoie des lignes regroupées par objet, sans position ; elle est donc présentée comme une liste d'objets et non comme de vraies cases.
- **Échange de sacs équipés** : nécessite un correctif côté serveur (voir ci-dessous).
- **Traductions** : l'allemand, l'espagnol et le français ont été rédigés sans relecture par des locuteurs natifs. Les clients `enGB` utilisent l'anglais.
- **Icônes et sons** : les chemins d'icônes et les noms de sons sont ceux du client 3.3.5a, mais un chemin erroné donnerait une icône verte ou du silence ; ils sont regroupés en tête des fichiers concernés pour être faciles à corriger.

### Correctif serveur optionnel

`server-patch/mod-multibot-bridge-bagswap.patch` modifie `mod-multibot-bridge` pour que `ITEM_MOVE` accepte les emplacements des sacs équipés (échange de sacs depuis la barre des sacs). Il s'applique avec `git apply` et demande de **recompiler le worldserver** ; il n'a pas encore été compilé ni validé en jeu. Sans lui, l'addon affiche un message explicite à la place.

---

## Structure du dépôt

```
README.md
MB_Companion/
  MB_Companion.toc
  Core.lua  Sound.lua  Widgets.lua  Grid.lua  UI.lua
  Bridge/       Dialogue avec MultiBot.Comm (files d'attente, enveloppes des réponses, détection des bots)
  Roster/       Groupe : données et vue
  Craft/        Artisanat : données, moteur de fabrication / achat, vue
  Inventory/    Inventaire : instantané, banques, échange, actions, vue, fenêtres
  Equipment/    Équipement : lecture par inspection, équiper / retirer, fenêtre
  Locales/      enUS (défaut), frFR, deDE, esES, enGB
  Libs/         LibStub, AceLocale-3.0 (Ace3)
server-patch/   Correctif optionnel pour mod-multibot-bridge
```

### Pour les développeurs

- Lua 5.1 du client 3.3.5a : pas de `C_Timer`, pas de `SetSize` / `SetShown` natifs (helpers `ns.Size`, `ns.SetShown`, `ns.SetEnabled`), minuteurs maison `ns.After` / `ns.Cancel`.
- Tout passe par la table globale `MB_Companion` ; seule la couche `Bridge/` parle à `MultiBot.Comm`. Les réponses de MultiBot sont **enveloppées** (consommer ce qui nous appartient, observer le reste, tout retransmettre) ; les actions sur objets sont observées et rafraîchies avec des délais propres, sans dépendre des callbacks.
- Textes : `Locales/*.lua` (AceLocale). Toute nouvelle clé s'ajoute dans les quatre fichiers avec les mêmes marqueurs `%d` / `%s`. Les clés construites à l'exécution passent par `ns.T`.
- Données sauvegardées : `MB_CompanionDB` (`MBCrafterDB` n'est conservée que pour reprendre les réglages de l'ancien nom).

---

## Crédits et licences

- **MultiBot Chatless** et **mod-multibot-bridge** : [Wishmaster117](https://github.com/Wishmaster117). MB_Companion n'existe que grâce à eux.
- **mod-playerbots** et **AzerothCore** pour les bots et le serveur.
- **LibStub** et **AceLocale-3.0** (Ace3), inclus dans `Libs/` sous leur licence d'origine (`Libs/LICENSE-Ace3.txt`).
- Auteur : **hypgawan**.

**Licence du projet** : à définir (aucun fichier `LICENSE` pour le moment).
