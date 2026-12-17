# Scroll for Mac ⇅

**Scroll for Mac** est une petite appli pour la barre des menus. Elle **remet la molette de la souris dans le sens de Windows** et te laisse garder (ou non) le sens « naturel » d'Apple sur le trackpad.

- Environ 200 lignes de Swift, lisibles et commentées, dans le dossier `Sources/`
- Compilée **sur ton Mac**, à partir du code source : aucun binaire n'est téléchargé
- Aucun accès réseau, aucune donnée enregistrée. L'appli voit uniquement les défilements, pas le clavier ni les clics
- Se lance toute seule au démarrage du Mac

---

## Installation (2 minutes)

### 1. Installer les outils de compilation d'Apple (une seule fois)

Ouvre le **Terminal** et tape :

```bash
xcode-select --install
```

Une fenêtre s'ouvre : clique sur **Installer**. Ce sont les outils officiels d'Apple. Xcode complet n'est **pas** nécessaire.

> Si tu vois « command line tools are already installed », c'est qu'ils sont déjà là. Passe à l'étape suivante.

### 2. Récupérer le projet et lancer l'installation

```bash
git clone https://github.com/alex-menet/scroll-for-mac.git
cd scroll-for-mac
./install.sh
```

Le script :
1. compile le code avec `swiftc` ;
2. crée `Scroll for Mac.app` et lui donne une signature locale (« ad hoc ») ;
3. copie l'appli dans `~/Applications` et la lance.

### 3. Donner l'autorisation Accessibilité

Au premier lancement, macOS affiche une fenêtre. Va dans **Réglages Système → Confidentialité et sécurité → Accessibilité** et **active « Scroll for Mac »**.

Quelques secondes plus tard, le menu de l'icône ⇅ affiche **✅ Actif**. C'est prêt.

> Cette autorisation est obligatoire. C'est elle qui permet à une appli de modifier les événements de la souris. Toutes les applis de ce genre (Scroll Reverser, Mos…) la demandent aussi.

---

## Questions fréquentes

### Est-ce qu'elle se lance toute seule quand j'allume le Mac ?

**Oui.** Au premier lancement, l'appli s'ajoute d'elle-même à **Réglages Système → Général → Ouverture**. macOS peut afficher une notification pour te le signaler. Pour désactiver ce lancement automatique, décoche **« Lancer au démarrage du Mac »** dans le menu ⇅.

> Sur macOS 12 (Monterey), cette option n'existe pas dans le menu. Ajoute l'appli à la main dans Préférences Système → Utilisateurs et groupes → Ouverture.

### Faut-il la laisser ouverte ?

**Oui, elle doit tourner en arrière-plan.** C'est elle qui inverse chaque défilement en direct. Si tu la quittes, le défilement revient au réglage normal de macOS.

Elle reste discrète : pas de fenêtre, pas d'icône dans le Dock, juste le ⇅ dans la barre des menus. Elle ne travaille que quand tu fais défiler, et sa consommation est négligeable.

---

## Utilisation

Clique sur l'icône **⇅** dans la barre des menus :

| Option | Par défaut | Effet |
|---|---|---|
| Inverser la souris (molette) | ✅ | La molette défile comme sous Windows |
| Inverser le trackpad | ❌ | Coche-la pour que le trackpad défile aussi comme sous Windows |
| Inverser aussi le défilement horizontal | ❌ | Applique aussi l'inversion au défilement gauche/droite |
| Lancer au démarrage du Mac | ✅ | Démarre l'appli automatiquement à l'allumage |

Les réglages sont conservés d'un lancement à l'autre.

### ⚠️ À combiner avec le réglage de macOS

Scroll for Mac inverse le sens **par rapport au réglage de macOS**. Laisse donc **« Défilement naturel » activé** (c'est le réglage par défaut, dans Réglages Système → Trackpad → Défilement et zoom). Ensuite :

- **Souris façon Windows, trackpad façon Mac** → coche seulement « Inverser la souris » (réglage par défaut) ;
- **Tout façon Windows** → coche « Inverser la souris » et « Inverser le trackpad ».

---

## Comment ça marche

Tout se passe dans [`Sources/ScrollInverter.swift`](Sources/ScrollInverter.swift) :

1. L'appli crée une **event tap** (`CGEvent.tapCreate`). C'est le mécanisme officiel de macOS pour intercepter des événements avant qu'ils n'arrivent aux autres applis. Elle écoute **uniquement** les événements `scrollWheel`.
2. Pour chaque défilement, elle regarde le champ `scrollWheelEventIsContinuous` :
   - `1` → défilement continu, au pixel près = **trackpad** (ou Magic Mouse) ;
   - `0` → défilement par crans = **molette de souris**.
3. Si l'option correspondante est cochée, elle inverse le signe des valeurs de déplacement (`DeltaAxis`, `PointDeltaAxis`, `FixedPtDeltaAxis`), puis laisse passer l'événement.

Le lancement au démarrage utilise `SMAppService`, l'API officielle d'Apple pour les éléments d'ouverture (macOS 13 et versions suivantes).

Les autres fichiers :
- [`Sources/AppDelegate.swift`](Sources/AppDelegate.swift) : l'icône, le menu et le lancement au démarrage ;
- [`Sources/main.swift`](Sources/main.swift) : le point d'entrée (appli sans fenêtre ni icône dans le Dock) ;
- [`Info.plist`](Info.plist) : la carte d'identité de l'appli ;
- [`install.sh`](install.sh) / [`uninstall.sh`](uninstall.sh) : les scripts d'installation et de désinstallation.

---

## Modifier l'appli

Modifie le code dans `Sources/`, puis relance :

```bash
./install.sh
```

> **Important :** chaque recompilation change la signature de l'appli. macOS la considère donc comme une nouvelle appli, et **il faut redonner l'autorisation Accessibilité** après chaque `./install.sh`. Le script remet l'ancienne autorisation à zéro pour éviter les doublons.

Quelques idées de modifications :
- changer les réglages par défaut : les valeurs `default:` dans l'`enum Prefs` ;
- n'inverser que certaines applis : récupérer l'appli au premier plan avec `NSWorkspace.shared.frontmostApplication` dans `tapCallback`.

---

## Désinstaller

```bash
./uninstall.sh
```

Le script arrête l'appli, la retire du lancement au démarrage, la supprime, efface ses réglages et retire son autorisation Accessibilité.

---

## Limites connues

- La **Magic Mouse** d'Apple envoie des défilements continus, comme un trackpad. Elle suit donc l'option « Inverser le trackpad ».
- Fonctionne sur macOS 12 (Monterey) et versions suivantes, sur les Mac Intel comme sur les Mac Apple silicon. Le lancement automatique depuis le menu demande macOS 13 (Ventura) ou une version plus récente.
