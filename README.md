<div align="center">

# 🎥 Milestone XTool

**Boîte à outils d'administration, d'audit et d'export pour Milestone XProtect VMS**

Interface graphique (WPF) construite sur le module PowerShell **MilestonePSTools** :
tableau de bord de santé du parc, exports **Excel / CSV / HTML**, snapshots en masse,
création d'alarmes et de groupes, le tout **sans toucher à la configuration par erreur**.

![Windows](https://img.shields.io/badge/Windows-10%2F11%20%7C%20Server%202016%2B-0078D6?logo=windows)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?logo=powershell)
![Langues](https://img.shields.io/badge/Langues-FR%20%7C%20EN-brightgreen)
[![Tests](https://github.com/tonym1109/MilestoneXTool/actions/workflows/ci.yml/badge.svg)](https://github.com/tonym1109/MilestoneXTool/actions/workflows/ci.yml)
[![Licence MIT](https://img.shields.io/badge/Licence-MIT-blue)](LICENSE)

Créé et maintenu par **Tony MATTINA**

</div>

---

## ✨ Pourquoi cet outil

Milestone XProtect ne propose pas nativement de vue d'ensemble simple de l'état d'un parc,
ni d'export exploitable de sa configuration. Milestone XTool comble ce manque :

- 🩺 **Tableau de bord santé** : caméras hors ligne, licences, rétention, en un coup d'œil
- 📊 **Exports** Excel / CSV et **rapport HTML** imprimable pour vos clients
- 📸 **Snapshots** en masse (live ou à une date donnée, presets PTZ)
- 🚨 **Création d'alarmes et de groupes en masse**, avec **mode simulation**
- ⚙️ **Entièrement paramétrable** depuis l'interface, réglages conservés lors des mises à jour
- 🌍 Interface **bilingue** (français / anglais), thème clair Windows 11

---

## 🚀 Lancement

1. Télécharger la dernière version : page [**Releases**](https://github.com/tonym1109/MilestoneXTool/releases/latest),
   fichier **`MilestoneXTool-<version>.zip`**
2. Décompresser l'archive : on obtient un dossier **`MilestoneXTool-<version>`**
3. Double-cliquer sur **`MilestoneXTool.bat`**

Au premier démarrage, l'outil crée dans son dossier un raccourci **`MilestoneXTool`** avec son
icône : c'est lui qu'on utilise ensuite. Un raccourci sur le Bureau se crée depuis
⚙ Paramètres → À propos → **Raccourci sur le Bureau**. Les deux sont remis à jour tout seuls
après une mise à jour (le dossier change de nom avec la version).

Une **seule fenêtre** de démarrage : elle charge les modules inclus dans l'outil, cherche une
mise à jour en arrière-plan, puis affiche le formulaire de connexion (serveur, compte Windows
courant / autre compte Windows / utilisateur Milestone, reconnexion automatique). La langue se
change en bas de la fenêtre (par défaut : celle de Windows). Une mise à jour éventuelle est proposée une fois connecté, dans un bandeau
de l'accueil (« Voir les nouveautés » / « Télécharger sur GitHub »).

La fenêtre principale a une **navigation à gauche** : **Accueil** (santé du parc et tâches courantes),
**Caméras** (tableau filtrable et détail), **Exports et captures**, **Modifications** (alarmes et
groupes, qui modifient le serveur) et **Journal**. Les actions tournent en arrière-plan : le panneau
**Tâches en cours** (en bas à droite) montre la progression, avec **Annuler** et **Ouvrir**.

> 💡 **Première utilisation sur un système en production ?** Activez le **mode simulation**
> (⚙ Paramètres → Sécurité) : les actions qui modifient le serveur afficheront ce qu'elles
> *feraient*, sans rien écrire.

---

## 🩺 Tableau de bord santé

Affiché dès la connexion (désactivable). Il interroge le serveur et présente :

| Indicateur | Contenu |
|---|---|
| **Caméras en ligne** | Caméras actives qui répondent / total des caméras actives |
| **Hors ligne** | Caméras actives qui ne répondent pas (détail dans la liste) |
| **Serveurs d'enregistrement** | Nombre de serveurs |
| **Alertes licence** | Licences expirées ou expirant sous *N* jours (réglable) |
| **Rétention minimale** | *(option)* plus courte durée d'enregistrement disponible |

Les **points d'attention** sont classés par gravité (Critique / Attention / Info).
Chaque point d'attention s'accompagne d'un **conseil**. Le bouton **Rapport client** produit un rapport autonome, lisible dans un navigateur et
imprimable en PDF : idéal à joindre à un compte rendu d'intervention.

---

## 🧰 Actions

Chaque bouton affiche une **bulle d'aide** au survol. Les actions qui **modifient** le
serveur portent la mention **Modifie le serveur** et demandent **toujours une confirmation**.

| Catégorie | Action | Modifie le serveur |
|---|---|:-:|
| 📸 Snapshots | Sélection · Toutes les caméras · Presets PTZ | — |
| 🛠️ Gestion | **Export Hardware (Excel)** avec préréglages de colonnes | — |
| 🛠️ Gestion | **Grouper par modèle** | ✅ |
| 🛠️ Gestion | **Créer des alarmes** en masse | ✅ |
| 📡 Monitoring | État des caméras · Dates d'enregistrement (CSV) | — |
| 🔍 Diagnostic | Statistiques d'enregistrement 7 j (CSV) · Licences | — |

À la fin d'une action, le bouton **Ouvrir** du panneau **Tâches en cours** ouvre directement le fichier produit.

### Préréglages d'export

L'export Excel propose des préréglages intégrés (*Standard, Inventaire matériel, Flux vidéo,
Audit complet*) et vous permet d'enregistrer les vôtres. Le dernier préréglage utilisé est
retenu. **Le mot de passe n'est jamais enregistré dans un préréglage** : l'exporter reste un
choix délibéré à chaque fois.

---

## ⚙️ Paramètres

Tout se règle depuis le bouton **⚙ Paramètres** (plus besoin d'éditer de fichier) :

| Section | Réglages |
|---|---|
| Général | Langue · **Nom de la société** (titre et rapports) |
| Fichiers de sortie | Dossier · horodatage des fichiers · ouverture automatique · qualité JPEG · séparateur et encodage CSV |
| Sécurité | **Mode simulation** · connexion automatique au dernier serveur |
| Diagnostic | **Journal détaillé** · ouverture du dossier des journaux |
| Tableau de bord | Analyse à la connexion · rétention · seuils d'alerte licence et rétention |
| Mises à jour | Vérification au démarrage |

Les réglages sont enregistrés dans `UserData/settings.json`. Ce dossier n'est **jamais**
remplacé par une mise à jour. Un ancien `config.json` (v4) est migré automatiquement.

---

## 🐞 Signaler un problème (journaux et pack diagnostic)

Chaque lancement est enregistré dans `Logs/MilestoneXTool_AAAA-MM-JJ.log` (conservé 30 jours) :
versions (application, PowerShell, Windows, modules), paramètres, actions lancées et leur durée,
et pour chaque erreur un **détail technique** (type d'erreur, fichier et ligne, pile d'appels).

Pour signaler un problème :

1. *(si le problème est difficile à reproduire)* **⚙ Paramètres → Journal détaillé**, puis refaire
   la manipulation : les étapes internes et les messages des modules Milestone sont aussi enregistrés
   (`Logs/Transcript_*.txt`). Penser à le désactiver ensuite.
2. Onglet **Journal d'activité → Créer un pack diagnostic** : décrire le problème en une phrase.
3. Envoyer le fichier `Diagnostic_AAAA-MM-JJ_HHmm.zip` créé dans le dossier de sortie.

Le pack est **anonymisé** : nom du poste, de l'utilisateur, du domaine, du serveur Milestone et
adresses IP sont remplacés par des repères (`[POSTE]`, `[SERVEUR]`, `[IP1]`…). La même adresse
garde le même repère, ce qui permet de suivre un équipement sans le connaître.

---

## 📋 Prérequis

- **Windows** 10 / 11 ou Windows Server 2016+
- **PowerShell 5.1** (inclus dans Windows)
- Accès réseau au **Management Server** Milestone XProtect
- **Excel facultatif** : sans Office, l'export bascule automatiquement sur le module *ImportExcel*

Rien à installer : les modules **MilestonePSTools** et **ImportExcel** sont inclus dans l'outil.

---

## 📦 Module embarqué (fonctionne sans Internet)

L'outil contient **la** version de MilestonePSTools pour laquelle il a été écrit et testé
(actuellement **25.2.61**, avec ImportExcel 7.8.10) : paquets officiels de PowerShell Gallery dans
`Dependencies/packages/`, avec leur empreinte SHA-512 dans `manifest.json`.

- **Premier démarrage** : le module est vérifié puis décompressé dans `Dependencies/` (environ
  260 Mo, une seule fois, progression affichée). Les démarrages suivants sont immédiats.
- **Toujours cette version** : même si une autre version de MilestonePSTools est installée sur le
  PC, l'outil charge celle du projet. Aucun téléchargement, aucun accès Internet nécessaire :
  il suffit de copier le dossier de l'outil chez le client.
- **Paquet endommagé** (téléchargement incomplet…) : la fenêtre de démarrage le signale ;
  re-téléchargez l'outil. En attendant, la version installée sur le PC est utilisée si elle existe,
  avec un avertissement.
- Le module fonctionne avec les versions de XProtect encore supportées par Milestone ; un
  XProtect très ancien peut poser problème.
- Mainteneur : changer de version avec `tools/Update-BundledModules.ps1` (voir
  [docs/MilestonePSTools-changelog.md](docs/MilestonePSTools-changelog.md)).

---

## 🔄 Mises à jour

Au démarrage, l'outil compare en arrière-plan sa version avec celle de la branche `main` de ce
dépôt. Si une version plus récente existe, l'accueil affiche un bandeau **« Installer la version X »** :

1. Confirmation, puis téléchargement de l'archive de la release, **vérifiée par son empreinte SHA256**.
2. L'outil se ferme, remplace ses fichiers (paramètres, journaux et exports conservés) et redémarre.
3. Si le dossier porte le nom de la version (`MilestoneXTool-5.7.1`), il est **renommé** avec la
   nouvelle version (`MilestoneXTool-5.8.0`). Pensez à mettre à jour un éventuel raccourci.

En cas d'échec, l'ancienne version est restaurée. Mise à jour manuelle : télécharger le ZIP de la
[dernière release](https://github.com/tonym1109/MilestoneXTool/releases/latest), le décompresser,
et recopier le dossier **`UserData`** (paramètres et préréglages).

La vérification peut être désactivée dans ⚙ Paramètres (« Vérifier les mises à jour au démarrage »).

---

## 📁 Structure du projet

```
MilestoneXTool-<version>/
├── MilestoneXTool.bat               # Point d'entrée (double-clic)
├── MilestoneXTool.lnk               # Raccourci avec l'icône (créé au démarrage)
├── tools/                           # Mainteneur (branche DEV) : version embarquée, publication
├── UserData/                        # Réglages et préréglages de l'utilisateur (auto)
├── Dependencies/packages/           # Modules embarqués (paquets + manifest.json)
├── Output/  Logs/                   # Résultats, journaux (auto)
├── src/
│   ├── Bootstrap.ps1                # Démarrage : ouvre la fenêtre unique (Launcher)
│   ├── App.ps1                      # Fenêtre principale : connexion, actions, tableau de bord
│   ├── Version.ps1                  # Numéro de version (source unique)
│   ├── Core/                        # Services réutilisables
│   │   ├── Show-Launcher.ps1        #   fenêtre de démarrage : vérifications puis connexion
│   │   ├── Settings.ps1             #   paramètres (validation, migration, sauvegarde)
│   │   ├── ExportPresets.ps1        #   préréglages d'export
│   │   ├── HealthSummary.ps1        #   analyse de santé + rapport HTML
│   │   ├── UiHelpers.ps1            #   chargement des fenêtres, garde-fou des modifications
│   │   ├── Write-ActivityLog.ps1    #   journal (format, détail des erreurs)
│   │   ├── Diagnostics.ps1          #   environnement, anonymisation, pack diagnostic
│   │   └── ...                      #   modules, journal, mise à jour, PTZ
│   ├── Actions/                     # Une fonctionnalité = un fichier
│   ├── UI/                          # Fenêtres XAML + Theme.xaml (couleurs et styles)
│   └── Lang/                        # Traductions fr.ps1 / en.ps1
└── tests/                           # Tests automatiques (Pester, branche DEV uniquement)
```

---

## 🧪 Développement

Le dépôt a **deux branches** :

| Branche | Rôle | Contenu |
|---|---|---|
| `main` | **Version livrable**, celle qu'on télécharge pour un site | uniquement les fichiers utiles au fonctionnement |
| `claude/zen-albattani-td6w9g` | **Développement (DEV)** | tout : code, tests automatiques (`tests/`), documentation technique (`docs/`), outils du mainteneur (`tools/`), CI |

Le contenu de `main` est défini par la liste blanche [`release-files.txt`](release-files.txt)
(sur DEV). La publication se fait avec `tools/Publish-ToMain.sh` : il prend un commit de DEV,
ne garde que les fichiers de la liste et l'ajoute **au-dessus** de `main` (l'historique n'est
jamais réécrit). On développe et on teste sur DEV ; on publie sur `main` quand la CI est verte.

Les tests tournent automatiquement sur GitHub (Windows PowerShell 5.1) à chaque modification
de DEV. Pour les lancer localement (depuis la branche DEV) :

```powershell
Install-Module Pester -MinimumVersion 5.5.0 -Force -SkipPublisherCheck
Invoke-Pester ./tests
```

Ils vérifient notamment que chaque texte existe dans les deux langues et que chaque contrôle
utilisé dans le code existe bien dans sa fenêtre.

---

<div align="center">
<sub>Milestone XProtect · tableau de bord santé · export Excel · MilestonePSTools GUI · audit vidéosurveillance</sub>
</div>

---

## 📄 Licence

Distribué sous licence [MIT](LICENSE) © Tony MATTINA.
