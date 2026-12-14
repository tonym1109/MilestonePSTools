$em  = [char]0x2014   # em dash, safe pour PowerShell 5.1
$ver = if ($script:AppVersion) { $script:AppVersion } else { '4.6' }

$script:T = @{
    # LAUNCHER (fenetre unique de demarrage)
    LN_Version        = 'Version {0} - Tony MATTINA'
    LN_ModuleMilestone = 'Module Milestone (MilestonePSTools)'
    LN_ModuleExcel    = 'Module Excel (ImportExcel)'
    LN_Checking       = 'Vérification...'
    LN_LocalCache     = 'cache local'
    LN_Installing     = 'installation...'
    LN_Missing        = 'absent'
    LN_Failed         = 'échec'
    LN_UpdChecking    = 'Recherche de mise à jour...'
    LN_UpdBackground  = 'en fond'
    LN_UpdUpToDate    = 'Application à jour'
    LN_UpdNetErr      = 'Mise à jour : vérification impossible'
    LN_UpdDisabled    = 'Mises à jour désactivées'
    LN_UpdAvailable   = 'Mise à jour {0} disponible'
    LN_StChecking     = 'Vérification des modules...'
    LN_StInstalling   = 'Installation de {0} depuis PowerShell Gallery (1 à 2 minutes)...'
    LN_StLoading      = 'Chargement des modules...'
    LN_StReady        = 'Tout est prêt, ouverture de la connexion...'
    LN_ErrNoInternet  = "Module(s) manquant(s) : {0}.`nAucune connexion Internet pour les installer. Connectez-vous puis réessayez, ou préparez un cache hors ligne sur un poste connecté (Options de démarrage)."
    LN_ErrInstall     = "Échec de l'installation de {0} :`n{1}"
    LN_ErrLoad        = "Impossible de charger les modules :`n{0}"
    LN_BtnRetry       = 'Réessayer'
    LN_BtnOptions     = 'Options de démarrage (hors ligne, cache)'
    LN_BtnOptionsHide = 'Masquer les options'
    LN_OptOffline     = 'Mode hors ligne actif : tous les modules sont dans le cache local (dossier Dependencies).'
    LN_OptPartial     = 'Cache hors ligne incomplet (manque : {0}). Les modules absents seront installés depuis Internet.'
    LN_OptOnline      = 'Le cache hors ligne permet d''utiliser l''outil sans Internet : les modules sont téléchargés dans le dossier Dependencies.'
    LN_BtnPrepareCache = 'Préparer le cache hors ligne'
    LN_BtnUpdateCache = 'Mettre à jour le cache'
    LN_BtnRecheck     = 'Vérifier à nouveau'
    LN_CachePreparing = 'Téléchargement de {0} pour usage hors ligne...'
    LN_CacheDone      = 'Cache hors ligne prêt.'
    LN_CacheError     = "Échec du cache hors ligne :`n{0}"
    LN_CacheNoInternet = 'Pas de connexion Internet : impossible de préparer le cache.'
    LN_Language       = 'Langue'
    LN_LangFr         = 'Français'
    LN_LangEn         = 'English'
    LN_ChecksDone     = 'Vérifications terminées'
    LN_ChipUpdate     = 'Mise à jour {0} disponible - proposée après connexion'
    LN_ConnectTitle   = 'Connexion au serveur'
    LN_Server         = 'Serveur de gestion'
    LN_AuthLabel      = 'Se connecter avec'
    LN_AuthWindows    = 'Mon compte Windows (recommandé)'
    LN_AuthWindowsOther = 'Un autre compte Windows'
    LN_AuthBasic      = 'Utilisateur Milestone (authentification de base)'
    LN_User           = 'Utilisateur'
    LN_Password       = 'Mot de passe'
    LN_AutoConnect    = 'Se connecter automatiquement la prochaine fois'
    LN_BtnConnect     = 'Se connecter'
    LN_Connecting     = 'Connexion à {0}...'
    LN_MilestoneDialog = 'Utiliser la fenêtre de connexion Milestone'
    LN_InfoTitle      = 'Bon à savoir'
    LN_InfoBody       = "Le compte doit être administrateur dans XProtect. L'outil n'enregistre jamais vos mots de passe."
    LN_SimTitle       = 'Mode essai activé'
    LN_SimBody        = "Rien ne sera modifié sur ce serveur tant que vous ne le désactivez pas (Paramètres > Sécurité)."
    LN_ErrServerEmpty = "Saisissez l'adresse du serveur de gestion."
    LN_ErrServerInvalid = "Adresse de serveur invalide. Exemples : srv01, srv01.exemple.local, https://srv01"
    LN_ErrCredentials = "Saisissez l'utilisateur et le mot de passe."
    LN_ConnectFailed  = "Connexion impossible :`n{0}"
    LN_AutoIn         = 'Connexion automatique à {0} dans {1} s...'
    LN_BtnCancel      = 'Annuler'

    # MISE A JOUR (proposee apres la connexion)
    SC_AppUpdateTitle     = 'Mise à jour disponible'
    SC_AppUpdateErr       = 'Erreur lors de la mise à jour : {0}'
    SC_AppUpdateUntrusted = "Source de mise à jour non fiable, téléchargement refusé :`n{0}"
    SC_AppUpdateBadHash   = "Empreinte SHA256 invalide.`nAttendu : {0}`nObtenu  : {1}"
    SC_SaveConfirm    = "Cette opération va télécharger les modules dans le dossier Dependencies/.`n`nVous pourrez ensuite copier tout le projet sur une machine sans Internet.`n`nContinuer ?"
    SC_SaveTitle      = 'Préparer le cache hors ligne'

    # MAIN WINDOW
    MW_StatusConnected   = 'Connecté'
    MW_LblOutputDir      = 'DOSSIER DE SORTIE'
    MW_BtnOutputDir      = 'Changer'
    MW_AppTitle          = "Milestone Toolkit $ver"
    MW_Version           = "v$ver - Tony MATTINA"
    MW_CbiLive           = 'Live (dernière image)'
    MW_CbiHistorique     = 'Image historique'
    MW_LblDate           = 'Date'
    MW_LblHeure          = 'Heure (HH : mm)'
    MW_BtnSnapshotSel    = 'Capture - caméra choisie'
    MW_BtnSnapshotAll    = 'Capture - toutes les caméras'
    MW_BtnPtz            = 'Capture - presets PTZ'
    MW_BtnExportHardware = 'Inventaire Excel'
    MW_BtnGroupByModel   = 'Grouper par modèle'
    MW_BtnAlarms         = 'Créer des alarmes'
    MW_BtnCameraStatus   = 'État des caméras'
    MW_BtnPlaybackReport = "Dates d'enregistrement"
    MW_BtnRecordingStats = "Statistiques d'enregistrement (7 jours)"
    MW_BtnLicenseInfo    = 'Licences'
    MW_BtnClearLog       = 'Effacer'
    MW_BtnLogFolder      = 'Dossier des journaux'
    MW_BtnDiagnostic     = 'Créer un pack diagnostic'
    MW_JournalHint       = "Un problème ? Cliquez sur 'Créer un pack diagnostic' et envoyez le fichier .zip obtenu."
    MW_BtnCancel         = 'Annuler'
    MW_LblJournal        = "Journal d'activité"
    MW_StatusCancelling  = 'Annulation en cours...'

    # APP MESSAGES
    App_DateMissing     = 'Veuillez sélectionner une date.'
    App_DateTitle       = 'Date manquante'
    App_HourInvalid     = 'Heure invalide. Entrez une valeur entre 0 et 23.'
    App_HourTitle       = 'Heure invalide'
    App_MinInvalid      = 'Minutes invalides. Entrez une valeur entre 0 et 59.'
    App_MinTitle        = 'Minutes invalides'
    App_ChooseDir       = 'Choisir le dossier de sortie'
    App_OutputChanged   = 'Dossier de sortie changé : {0}'
    App_Started         = 'Application démarrée. Connecté au serveur Milestone.'
    App_OutputDir       = 'Dossier de sortie : {0}'
    App_ActionDone      = 'Action terminée avec succès.'
    App_ActionCancelled = 'Opération annulée.'
    App_Closing         = "Fermeture de l'application"
    App_ConnectFailedTitle = 'Connexion échouée'
    App_ConnectFailed   = "Impossible de se connecter au serveur Milestone.`n`n{0}"

    # ACTION NAMES
    Act_SnapshotSel  = 'Capture - caméra choisie'
    Act_SnapshotAll  = 'Capture - toutes les caméras'
    Act_SnapshotPtz  = 'Capture - presets PTZ'
    Act_ExportHW     = 'Inventaire Excel'
    Act_GroupModel   = 'Grouper par modèle'
    Act_Alarms       = 'Création d''alarmes'
    Act_CamStatus    = 'État des caméras'
    Act_Playback     = "Dates d'enregistrement"
    Act_RecStats     = "Statistiques d'enregistrement (7 jours)"
    Act_License      = 'Licences'

    # ALARM BUILDER DIALOG
    AL_Title             = 'Création d''alarmes'
    AL_Header            = 'Création d''alarmes en masse'
    AL_Subtitle          = 'Crée des définitions d''alarme sur plusieurs caméras à la fois.'
    AL_ModeLabel         = 'Réglages'
    AL_ModeNew           = 'Nouvelle alarme'
    AL_ModeDup           = 'Dupliquer une existante'
    AL_GroupLabel        = "Groupe d'événement"
    AL_EventLabel        = "Type d'événement"
    AL_PriorityLabel     = 'Priorité'
    AL_CategoryLabel     = 'Catégorie'
    AL_InstrLabel        = 'Instructions (optionnel)'
    AL_DupLabel          = 'Alarme à dupliquer'
    AL_DupInfo           = 'Les réglages de "{0}" (type, priorité, catégorie) seront repris.'
    AL_ScopeLabel        = 'Portée'
    AL_ScopeAll          = 'Toutes les caméras'
    AL_ScopeSel          = 'Sélection de caméras'
    AL_PickBtn           = 'Choisir les caméras...'
    AL_PickTitle         = 'Sélectionner les caméras'
    AL_SelCount          = '{0} caméra(s) sélectionnée(s)'
    AL_GranLabel         = 'Création'
    AL_GranGlobal        = 'Une seule alarme (globale)'
    AL_GranPer           = 'Une alarme par caméra'
    AL_NameLabel         = "Nom de l'alarme"
    AL_NameTemplateLabel = 'Modèle de nom'
    AL_NameHint          = 'Utilisez {camera} pour insérer le nom de la caméra (sinon il est ajouté à la fin).'
    AL_DefaultOpt        = '(par défaut)'
    AL_NoneOpt           = '(aucune)'
    AL_BtnCancel         = 'Annuler'
    AL_BtnCreate         = 'Créer'
    AL_ValNoEvent        = "Choisissez un groupe et un type d'événement."
    AL_ValNoDup          = 'Choisissez une alarme à dupliquer.'
    AL_ValNoCams         = 'Aucune caméra sélectionnée.'
    AL_ValNoName         = "Indiquez un nom d'alarme."
    AL_ErrOptions        = 'Impossible de lire les options d''alarme du serveur : {0}'
    AL_ErrEvents         = 'Impossible de lister les types d''événement : {0}'
    AL_ErrNoGuid         = 'Identifiant du groupe ou du type d''événement introuvable. Réessayez en resélectionnant le type.'
    AL_NoEventsForGroup  = 'Aucun type d''événement connu pour ce groupe. Choisissez un autre groupe.'
    AL_PreflightFail     = 'Ce type d''événement n''est pas utilisable comme déclencheur d''alarme (serveur : {0}). Aucune alarme créée. Choisissez un autre type d''événement.'
    AL_Cancelled         = 'Création d''alarmes annulée.'
    AL_LogPerCam         = 'Création d''une alarme par caméra ({0} caméras)...'
    AL_LogOk             = 'Alarme créée : {0}'
    AL_LogErr            = 'ERREUR ({0}) : {1}'
    AL_LogCancelled      = 'Annulé ({0}/{1}).'
    AL_LogDonePer        = 'Terminé : {0} alarme(s) créée(s), {1} erreur(s).'
    AL_LogDoneGlobal     = 'Alarme globale créée avec succès.'

    # EXPORT HARDWARE DIALOG
    EH_DialogTitle   = "Options d'export"
    EH_SelectCols    = "Sélectionnez les colonnes à inclure dans l'export :"
    EH_BtnSelectAll  = 'Tout cocher'
    EH_BtnDeselAll   = 'Tout décocher'
    EH_GrpHardware   = 'Informations hardware'
    EH_GrpFlux       = 'Flux vidéo'
    EH_GrpRetention  = 'Rétention'
    EH_GrpOptions    = 'Options'
    EH_ChkNom        = 'Nom'
    EH_ChkFabricant  = 'Fabricant'
    EH_ChkModele     = 'Modèle'
    EH_ChkIP         = 'IP'
    EH_ChkMAC        = 'MAC'
    EH_ChkFirmware   = 'Firmware'
    EH_ChkServeurRec = 'Serveur Enreg.'
    EH_ChkUser       = 'Utilisateur'
    EH_ChkPassword   = 'Mot de passe (!)'
    EH_ChkCodecRec   = 'Codec (Enreg.)'
    EH_ChkResRec     = 'Résolution (Enreg.)'
    EH_ChkFpsRec     = 'FPS (Enreg.)'
    EH_ChkCodecLive  = 'Codec (Live)'
    EH_ChkResLive    = 'Résolution (Live)'
    EH_ChkFpsLive    = 'FPS (Live)'
    EH_ChkFluxSupp   = 'Flux supplémentaires'
    EH_ChkRetention  = 'Rétention disponible'
    EH_ChkImagesRef  = 'Images de référence (dossier personnalisé)'
    EH_ChkSnapshotJ7 = 'Capture J-7 (comparaison historique)'
    EH_ChkSnapshot   = 'Capture live (dernière image)'
    EH_GrpMiseEnPage  = 'Répartition par feuille'
    EH_LblRowsPerPage = 'Caméras par feuille :'
    EH_RppUnlimited   = 'Illimité'
    EH_BtnCancel     = 'Annuler'
    EH_BtnExport     = 'Exporter'
    EH_NoColumn      = 'Veuillez sélectionner au moins une colonne.'
    EH_NoColumnTitle = 'Aucune colonne sélectionnée'
    EH_Cancelled     = "Export annulé par l'utilisateur."
    EH_RefImagesFolderPrompt = 'Sélectionnez le dossier contenant les images de référence'

    # EXCEL
    XL_FileName     = 'Liste_des_Cameras.xlsx'
    XL_SheetName    = 'Cameras'
    XL_Nom          = 'Nom'
    XL_Fabricant    = 'Fabricant'
    XL_Modele       = 'Modele'
    XL_IP           = 'IP'
    XL_MAC          = 'MAC'
    XL_Firmware     = 'Firmware'
    XL_ServeurRec   = 'ServeurRec'
    XL_Utilisateur  = 'Utilisateur'
    XL_MotDePasse   = 'MotDePasse'
    XL_CodecEnreg   = 'Codec (Enreg.)'
    XL_ResEnreg     = 'Resolution (Enreg.)'
    XL_FpsEnreg     = 'FPS (Enreg.)'
    XL_CodecLive    = 'Codec (Live)'
    XL_ResLive      = 'Resolution (Live)'
    XL_FpsLive      = 'FPS (Live)'
    XL_FluxSupp     = 'Flux supplementaires'
    XL_Retention    = 'Retention disponible'
    XL_ImagesRef    = 'Images de reference'
    XL_SnapshotJ7   = 'Snapshot J-7'
    XL_Snapshot     = 'Snapshot Live'
    XL_Aucun        = 'Aucun'
    XL_ExtraFlux    = '{0} flux supp.'

    # EXPORT HARDWARE LOGS
    EH_LogGenerating  = 'Génération du rapport hardware...'
    EH_LogFound       = '{0} équipements trouvés.'
    EH_LogLoadCams    = 'Chargement des objets caméra...'
    EH_LogStreams      = 'Récupération des configurations de flux vidéo...'
    EH_LogStreamsOk   = '{0} flux trouvés pour {1} caméras.'
    EH_LogStreamsErr   = 'AVERTISSEMENT : Impossible de récupérer les flux vidéo : {0}'
    EH_LogPlayback    = "Récupération des dates d'enregistrement..."
    EH_LogPlaybackOk  = 'Dates récupérées pour {0} caméras.'
    EH_LogPlaybackErr = "AVERTISSEMENT : Impossible de récupérer les dates d'enregistrement : {0}"
    EH_LogExcelFallback        = "Excel n'est pas installé. Passage en mode ImportExcel."
    EH_LogNoExcelNoData        = "Aucun export possible sans Excel ou ImportExcel."
    EH_LogSnaps       = 'Récupération des captures live...'
    EH_LogSnapsJ7     = 'Récupération des captures J-7 ({0})...'
    EH_LogSnapOk      = '  [OK {0}/{1}] {2}'
    EH_LogSnapEmpty   = "  AVERTISSEMENT : Capture vide '{0}'"
    EH_LogSnapErr     = "  AVERTISSEMENT : '{0}' : {1}"
    EH_LogSnapsDone   = '{0} / {1} captures récupérés.'
    EH_LogSnapTimeout = 'AVERTISSEMENT : Délai dépassé pour les captures - opération interrompue après 10 min.'
    EH_LogRefImages      = 'Recherche des images de référence dans : {0}'
    EH_LogRefImagesDone  = '{0} / {1} images de référence trouvées.'
    EH_LogRefImgMissing  = "  AVERTISSEMENT : Image de référence introuvable pour '{0}'"
    EH_LogBuilding    = 'Construction du fichier Excel...'
    EH_LogCancelled   = 'AVERTISSEMENT : Opération annulée après {0} / {1} caméras.'
    EH_LogCamRow      = '[{0}/{1}] {2}'
    EH_LogImgErr      = "  AVERTISSEMENT : Image '{0}' : {1}"
    EH_LogSaved       = 'Rapport exporté : {0}'
    EH_LogNoExcel       = "AVERTISSEMENT : Excel non détecté sur ce poste. Tentative via ImportExcel..."
    EH_LogInstallExcel  = 'Téléchargement du module ImportExcel depuis PowerShell Gallery (peut prendre 1 à 2 min)...'
    EH_LogSubproc       = 'Création du fichier Excel via sous-processus...'
    EH_LogExcelLocked   = "ATTENTION: Impossible de supprimer l'ancien fichier Excel. Fermez-le s'il est ouvert, puis relancez l'export."

    # CAMERA STATUS
    CS_LogQuerying  = "Interrogation de l'Event Server..."
    CS_LogError     = 'ERREUR: Get-ItemState : {0}'
    CS_LogFound     = '{0} caméras interrogées.'
    CS_LogCancelled = 'AVERTISSEMENT : Opération annulée après {0} / {1}.'
    CS_LogOk        = '  [OK] {0}'
    CS_LogErr       = '  ERREUR: {0} : {1}'
    CS_LogDisabled  = '  ({0} caméra(s) désactivée(s) ignorée(s))'
    CS_LogKo        = 'AVERTISSEMENT : {0} caméra(s) hors ligne ou en erreur sur {1} actives.'
    CS_LogAllOk     = 'Toutes les caméras actives ({0}) sont opérationnelles.'
    CS_LogExported  = 'Rapport exporté : {0}'
    CS_CsvNom       = 'Nom'
    CS_CsvEtat      = 'Etat'
    CS_CsvType      = 'Type'
    CS_CsvOk        = 'OK'
    CS_CsvFileName  = 'Etat_Cameras.csv'

    # PLAYBACK REPORT
    PR_LogCams      = 'Récupération des caméras...'
    PR_LogFound     = "{0} caméras trouvées. Interrogation du SDK en parallèle..."
    PR_LogDataReceived = '{0} résultats reçus. Traitement...'
    PR_LogError     = 'ERREUR: Get-PlaybackInfo : {0}'
    PR_LogCancelled = 'AVERTISSEMENT : Opération annulée après {0} / {1}.'
    PR_LogRow       = '  {0} : {1} -> {2} ({3})'
    PR_LogNoRec     = '  AVERTISSEMENT : {0} : aucun enregistrement trouvé'
    PR_LogExported  = 'Rapport exporté : {0}'
    PR_CsvNom       = 'Nom'
    PR_CsvPremier   = 'PremierEnreg'
    PR_CsvDernier   = 'DernierEnreg'
    PR_CsvDuree     = 'DureeDisponible'
    PR_CsvFileName  = 'Dates_Enregistrement.csv'
    PR_DurDays      = '{0}j {1}h'
    PR_DurHours     = '{0}h {1}m'

    # RECORDING STATS
    RS_LogPeriod    = 'Période analysée : {0} -> {1}'
    RS_LogCams      = 'Récupération des caméras...'
    RS_LogFound     = '{0} caméras trouvées.'
    RS_LogCancelled = 'AVERTISSEMENT : Opération annulée après {0} / {1} caméras.'
    RS_LogProgress  = '[{0}/{1}] {2}'
    RS_LogRec       = '  Enreg. : {0} séquences | {1} | {2}'
    RS_LogRecWarn   = '  AVERTISSEMENT : Stats enregistrement : {0}'
    RS_LogMot       = '  Motion : {0} séquences | {1}'
    RS_LogMotWarn   = '  AVERTISSEMENT : Stats mouvement : {0}'
    RS_LogLiveWarn  = '  AVERTISSEMENT : Stats live : {0}'
    RS_LogLiveOk    = 'Statistiques vidéo reçues pour {0} caméras.'
    RS_LogLive      = '  Live   : {0} FPS | {1} kbps | {2}'
    RS_LogExported  = 'Rapport exporté : {0}'
    RS_CsvNom       = 'Nom'
    RS_CsvActive    = 'Active'
    RS_CsvSeqRec    = 'Sequences_Rec'
    RS_CsvPctRec    = 'PctTemps_Rec'
    RS_CsvTimeRec   = 'TempsEnregistre'
    RS_CsvSeqMot    = 'Sequences_Motion'
    RS_CsvPctMot    = 'PctTemps_Motion'
    RS_CsvFps       = 'FPS_Live'
    RS_CsvBitrate   = 'Bitrate_Live_kbs'
    RS_CsvRes       = 'Resolution'
    RS_CsvFileName  = 'Stats_Enregistrement.csv'
    RS_DurDays      = '{0}j {1}h {2}m'
    RS_DurHours     = '{0}h {1}m'

    # SNAPSHOT ALL
    SA_LogCams      = 'Récupération de la liste des caméras...'
    SA_LogFound     = '{0} caméras trouvées. Capture en cours...'
    SA_LogHistorique = 'Mode historique : {0}'
    SA_LogCancelled = 'AVERTISSEMENT : Opération annulée avant lancement.'
    SA_LogOk        = '  [OK {0}/{1}] {2}'
    SA_LogError     = "  ERREUR '{0}': {1}"
    SA_LogDone      = '{0} captures enregistrées dans : {1}'
    SA_LogDoneErr   = '{0} captures enregistrées, {1} échecs dans : {2}'


    # SNAPSHOT SELECTED
    SS_LogOpening   = 'Ouverture du sélecteur de caméra...'
    SS_LogNone      = 'Aucune caméra sélectionnée. Opération annulée.'
    SS_LogHistorique = 'Mode historique : {0}'
    SS_LogCapturing = "Capture de l'image de '{0}'..."
    SS_LogSaved     = 'Capture enregistrée dans : {0}'
    SS_LogError     = "ERREUR: Échec de la capture de '{0}' : {1}"

    # PTZ SNAPSHOT
    PTZ_LogSelecting = 'Sélection des caméras PTZ...'
    PTZ_LogNone      = 'Aucune caméra PTZ avec presets sélectionnée.'
    PTZ_LogFound     = '{0} caméra(s) PTZ avec presets trouvée(s).'
    PTZ_LogHistorique = 'Mode historique : {0}'
    PTZ_LogCamera    = "Caméra '{0}' : {1} preset(s)."
    PTZ_LogMoving    = "  Déplacement vers preset '{0}'..."
    PTZ_LogPosErr    = '  AVERTISSEMENT : Vérification de position échouée: {0}'
    PTZ_LogCapturing = '  Capture de l''image...'
    PTZ_LogSaved     = "  Capture '{0}' enregistrée."
    PTZ_LogError     = "ERREUR: Capture '{0}' échouée : {1}"
    PTZ_LogDone      = 'Capture PTZ terminée. Fichiers dans : {0}'
    PTZ_LogCancelled = 'AVERTISSEMENT : Opération annulée.'

    # GROUP BY MODEL
    GM_LogRetrieving   = 'Récupération des informations caméras...'
    GM_LogFound        = '{0} caméras trouvées.'
    GM_LogParentCreated = "Dossier parent '{0}' créé."
    GM_LogModels       = '{0} modèles différents détectés.'
    GM_LogCancelled    = 'AVERTISSEMENT : Opération annulée après {0} / {1} modèles.'
    GM_LogModel        = "Modèle '{0}' : {1} caméra(s) ajoutée(s)."
    GM_LogDone         = 'Organisation par modèle terminée.'
    GM_LogModelError   = "AVERTISSEMENT : Erreur sur le modèle '{0}' : {1}"
    LI_LogCareProp     = '  {0,-14} : {1}'
    GM_Unknown         = 'Inconnu'
    GM_ParentFolder    = 'Modele'

    # LICENSE INFO
    LI_LogHeader     = '--- Produits licenciés ---'
    LI_LogNone       = '  Aucun produit licencié trouvé.'
    LI_LogProduct    = 'Produit : {0}'
    LI_LogExpired    = '  ERREUR: Licence expirée le {0} ({1} jours dépassés)'
    LI_LogExpSoon    = '  AVERTISSEMENT : Expiration le {0} (dans {1} jours)'
    LI_LogExpiry     = '  Expiration      : {0} (dans {1} jours)'
    LI_LogExpiryRaw  = '  Expiration      : {0}'
    LI_LogPerpetual  = '  Expiration      : Aucune (licence perpétuelle)'
    LI_LogSlc        = '  SLC             : {0}'
    LI_LogDetailHeader = '--- Détail des canaux ---'
    LI_LogDetail       = '  {0,-20}: {1} actives, {2} en grâce, {3} non licenciés'
    LI_LogError        = 'ERREUR: Get-LicensedProducts : {0}'

    # ================================================================
    # V5 - CONNEXION, NAVIGATION, AIDE CONTEXTUELLE
    # ================================================================
    MW_BtnSettings       = 'Paramètres'
    MW_BtnOpenOutput     = 'Ouvrir'
    MW_BtnChangeServer   = 'Changer de serveur'
    MW_StatusDisconnected = 'Non connecté'
    MW_SimulationBanner  = 'MODE ESSAI ACTIF  -  aucune modification ne sera envoyée au serveur (Paramètres > Sécurité).'
    TT_SnapshotSel  = 'Capture une image de la caméra choisie dans le sélecteur Milestone. Lecture seule.'
    TT_LogFolder    = "Ouvre le dossier Logs : un fichier journal par jour, conservé 30 jours."
    TT_Diagnostic   = 'Crée une archive .zip anonymisée (journaux des 7 derniers jours, versions, paramètres) à envoyer pour analyse.'
    TT_SnapshotAll  = 'Capture une image de chaque caméra du système (live ou à la date choisie). Lecture seule.'
    TT_Ptz          = 'Déplace les caméras PTZ choisies sur chacun de leurs presets et capture une image à chaque position.'
    TT_ExportHW     = 'Génère un classeur Excel du matériel : colonnes au choix, préréglages, captures. Lecture seule.'
    TT_GroupModel   = 'Crée dans le serveur des groupes de caméras classés par modèle. MODIFIE la configuration (confirmation demandée).'
    TT_Alarms       = 'Crée des définitions d''alarme en masse. MODIFIE la configuration (confirmation demandée).'
    TT_CamStatus    = 'État temps réel de chaque caméra (en ligne / hors ligne). Export CSV. Lecture seule.'
    TT_Playback     = 'Premier et dernier enregistrement disponibles par caméra. Export CSV. Lecture seule.'
    TT_RecStats     = 'Statistiques d''enregistrement et de mouvement sur 7 jours (FPS, débit, résolution). Export CSV. Lecture seule.'
    TT_License      = 'Produits licenciés, dates d''expiration et canaux utilisés. Lecture seule.'
    CN_Changing     = 'Changement de serveur...'
    CN_Connected    = 'Connecté à {0}'
    CN_Disconnected = 'Déconnecté du serveur.'
    App_OpenFailed  = "Impossible d'ouvrir : {0}"
    App_ResultReady = 'Résultat : {0}'
    App_ConnectRetry = 'Voulez-vous réessayer ?'

    # ================================================================
    # V5 - TABLEAU DE BORD SANTE
    # ================================================================
    Act_Dashboard      = 'Analyse de santé du parc'
    DB_Title           = 'Santé du parc vidéo'
    DB_ChkRetention    = "Inclure l'analyse de rétention (plus long)"
    DB_LogStep         = 'Collecte : {0}...'
    DB_LogSectionErr   = "AVERTISSEMENT : {0} indisponible : {1}"
    DB_LogDone         = "Analyse terminée : {0} point(s) d'attention."
    DB_ReportSaved     = 'Rapport client enregistré : {0}'
    DB_ReportFileName  = 'Rapport_Sante.html'
    DB_NoData          = "Lancez d'abord l'analyse de santé (bouton 'Lancer l'analyse' de l'accueil)."
    DB_SectionCameras  = 'Caméras'
    DB_SectionStates   = 'État temps réel'
    DB_SectionServers  = "Serveurs d'enregistrement"
    DB_SectionLicenses = 'Licences'
    DB_SectionRetention = 'Rétention'
    HS_CamNotResponding  = 'Ne répond pas (état : {0})'
    HS_LicExpired        = 'Licence expirée depuis le {0}'
    HS_LicExpiresSoon    = 'Expire le {0} (dans {1} jour(s))'
    HS_LicNotLicensed    = '{0} équipement(s) sans licence'
    HS_LicInGrace        = '{0} équipement(s) en période de grâce'
    HS_RetNoRecording    = 'Aucun enregistrement disponible'
    HS_RetShort          = 'Rétention de {0} jour(s), inférieure au seuil de {1} jour(s)'
    HS_RetStale          = 'Dernier enregistrement il y a {0} h'
    HS_SectionUnavailable = 'Données indisponibles : {0}'
    HS_StatusOK          = 'Tout est en ordre'
    HS_StatusWarning     = 'Points à surveiller'
    HS_StatusCritical    = 'Action requise'
    HS_SevCritical       = 'Critique'
    HS_SevWarning        = 'Attention'
    HS_SevInfo           = 'Info'
    HS_CatCamera         = 'Caméra'
    HS_CatLicense        = 'Licence'
    HS_CatRetention      = 'Rétention'
    HS_CatCollect        = 'Collecte'
    HS_CardCameras       = 'Caméras en ligne'
    HS_CardCamerasSub    = '{0} désactivée(s)'
    HS_CardOffline       = 'Hors ligne'
    HS_CardOfflineSub    = '{0} état inconnu'
    HS_CardServers       = "Serveurs d'enregistrement"
    HS_CardLicenses      = 'Alertes licence'
    HS_CardLicensesSub   = 'expirées ou proches'
    HS_CardRetention     = 'Rétention minimale'
    HS_CardRetentionSub  = 'moyenne : {0} j'
    HS_ReportTitle       = 'Rapport de santé du système vidéo'
    HS_IssuesTitle       = "Points d'attention"
    HS_NoIssues          = "Aucun point d'attention."
    HS_ColSeverity       = 'Gravité'
    HS_ColCategory       = 'Catégorie'
    HS_ColSubject        = 'Élément'
    HS_ColDetail         = 'Détail'

    # ================================================================
    # V5 - PARAMETRES
    # ================================================================
    ST_Title          = 'Paramètres'
    ST_SecGeneral     = 'Général'
    ST_Language       = 'Langue (appliquée au prochain démarrage)'
    ST_Company        = 'Nom de la société (affiché dans les rapports et le titre)'
    ST_SecOutput      = 'Fichiers de sortie'
    ST_OutputDir      = 'Dossier de sortie'
    ST_Browse         = 'Parcourir...'
    ST_Timestamp      = "Ajouter la date et l'heure au nom des fichiers (conserve l'historique)"
    ST_OpenAfter      = 'Ouvrir automatiquement le résultat après un export'
    ST_Quality        = 'Qualité des captures JPEG : {0}'
    ST_CsvDelimiter   = 'Séparateur CSV'
    ST_CsvEncoding    = 'Encodage CSV'
    ST_DelimTab       = 'Tabulation'
    ST_SecSafety      = 'Sécurité'
    ST_Simulation     = 'Mode essai : les actions qui modifient le serveur sont seulement simulées'
    ST_SimulationHint = "Recommandé pour découvrir l'outil sur une installation en production."
    ST_AutoLogin      = 'Connexion automatique au dernier serveur utilisé'
    ST_SecDiagnostic  = 'Diagnostic'
    ST_DebugLog       = 'Journal détaillé (pour analyser un problème)'
    ST_DebugLogHint   = "Enregistre beaucoup plus d'informations (étapes internes, durées, messages des modules Milestone). À activer pour reproduire un problème, puis à désactiver."
    ST_OpenLogs       = 'Ouvrir le dossier des journaux'
    ST_BackgroundTasks     = 'Exécuter les actions en arrière-plan (la fenêtre reste utilisable)'
    ST_BackgroundTasksHint = "Recommandé. Décochez seulement si une action ne fonctionne pas : elles s'exécuteront comme avant, la fenêtre pouvant se figer pendant une action."
    TK_Queued         = "'{0}' en file d'attente ({1} tâche(s) avant elle)."
    TK_FallbackWarn   = "Exécution en arrière-plan indisponible ({0}). Les actions s'exécutent en mode classique pour cette session (la fenêtre peut se figer pendant une action)."
    TK_ConnectionLost = "Le serveur Milestone ne répond plus. Utilisez 'Changer de serveur' pour vous reconnecter."
    TK_CloseBusy      = "Une action est en cours ({0}). Quitter quand même ? L'action sera interrompue."
    DG_Title          = 'Pack diagnostic'
    DG_NotesPrompt    = "Décrivez le problème en quelques mots (facultatif) : ce que vous faisiez, ce qui s'est passe."
    DG_Done           = 'Pack diagnostic créé ({0} fichier(s) journal inclus).'
    DG_Anonymized     = 'Le nom du poste, de l''utilisateur, du serveur et les adresses IP ont été remplacés par des repères.'
    ST_SecDashboard   = 'Tableau de bord'
    ST_DbRefresh      = 'Analyser automatiquement à la connexion'
    ST_DbRetention    = "Inclure l'analyse de rétention (plus long sur les gros parcs)"
    ST_DbLicDays      = 'Alerte licence : jours avant expiration'
    ST_DbRetDays      = 'Alerte rétention : nombre de jours minimum'
    ST_SecUpdate      = 'Mises à jour'
    ST_AutoUpdate     = 'Vérifier les mises à jour au démarrage'
    ST_BtnDefaults    = 'Valeurs par défaut'
    ST_BtnCancel      = 'Annuler'
    ST_BtnSave        = 'Enregistrer'
    ST_Saved          = 'Paramètres enregistrés.'
    ST_LangChanged    = 'La nouvelle langue sera appliquée au prochain démarrage.'
    ST_InvalidNumber  = 'Valeur invalide pour : {0}'
    ST_SaveError      = "Impossible d'enregistrer les paramètres : {0}"
    ST_DefaultsConfirm = 'Remettre tous les paramètres à leur valeur par défaut ?'

    # ================================================================
    # V5 - PREREGLAGES D'EXPORT
    # ================================================================
    EP_Label           = 'Préréglage'
    EP_PresetStandard  = 'Standard'
    EP_PresetInventory = 'Inventaire matériel'
    EP_PresetStreams   = 'Flux vidéo'
    EP_PresetFull      = 'Audit complet'
    EP_Custom          = '(personnalisé)'
    EP_UserSuffix      = '  (perso)'
    EP_BtnSave         = 'Enregistrer...'
    EP_BtnDelete       = 'Supprimer'
    EP_PromptName      = 'Nom du préréglage :'
    EP_PromptTitle     = 'Enregistrer le préréglage'
    EP_Saved           = 'Préréglage "{0}" enregistré.'
    EP_DeleteConfirm   = 'Supprimer le préréglage "{0}" ?'
    EP_PasswordNote    = "Le mot de passe n'est jamais enregistré dans un préréglage."
    EP_SaveError       = "Impossible d'enregistrer le préréglage : {0}"

    # ================================================================
    # V5 - SECURITE DES ACTIONS QUI MODIFIENT LE SERVEUR
    # ================================================================
    SF_ConfirmTitle  = 'Confirmer la modification du serveur'
    SF_GroupConfirm  = "Cette action va créer ou compléter des groupes de caméras dans le dossier '{0}' du serveur :`n`n  - {1} modèle(s)`n  - {2} caméra(s)`n`nContinuer ?"
    SF_AlarmConfirm  = "{0} définition(s) d'alarme vont être créée(s) sur le serveur.`n`nContinuer ?"
    SF_Simulated     = '[SIMULATION] {0}'
    SF_SimGroup      = "Groupe '{0}' : {1} caméra(s) à ajouter"
    SF_SimAlarm      = "Alarme '{0}' serait créée"
    SF_SimDone       = 'Simulation terminée : aucune modification envoyée au serveur.'
    SF_UserCancelled = "Opération annulée par l'utilisateur."

    # ================================================================
    # V5.2 - FENETRE PRINCIPALE (navigation, accueil, cameras, taches)
    # ================================================================
    NV_Home            = 'Accueil'
    NV_Cameras         = 'Caméras'
    NV_Exports         = 'Exports et captures'
    NV_Changes         = 'Modifications'
    NV_Journal         = 'Journal'
    MW_ModeEssai       = 'Mode essai'
    MW_BtnLaunch       = 'Lancer'
    HM_UpdateText      = 'La version {0} est disponible.'
    HM_UpdateSub       = "L'outil se fermera pendant l'installation."
    HM_UpdateNotes     = 'Voir les nouveautés'
    HM_UpdateInstall   = 'Installer'
    HM_Dismiss         = 'Masquer'
    HM_SiteSubNone     = 'Connecté au serveur {0}'
    HM_SiteSub         = "{0} caméras - {1} serveur(s) d'enregistrement"
    HM_NotAnalysedTitle = 'État de santé : pas encore analysé'
    HM_NotAnalysedBody = "L'analyse vérifie les caméras hors ligne, les licences et les serveurs. Elle ne modifie rien et prend environ une minute. Vous pouvez continuer à utiliser l'outil pendant ce temps."
    HM_BtnAnalyse      = "Lancer l'analyse"
    HM_BtnRerun        = "Relancer l'analyse"
    HM_BtnClientReport = 'Rapport client'
    HM_PrevAnalysis    = "Dernière analyse ({0}) : {1} - {2} point(s) d'attention"
    HM_AnalysedAt      = 'Analysé à {0} - durée {1} s'
    HM_RingOnline      = 'en ligne'
    HM_RingIssues      = "{0} point(s) d'attention"
    HM_KpiLicense      = 'Licences : jours avant expiration'
    HM_KpiLicenseNone  = 'aucune échéance'
    HM_KpiDays         = '{0} j'
    HM_Advice          = 'Conseil : {0}'
    HM_LinkCameras     = 'Voir la liste'
    HM_TasksTitle      = 'Tâches courantes'
    HM_TasksHint       = "Survolez une tâche pour savoir ce qu'elle fait"
    HM_TagRead         = 'Lecture seule'
    HM_TagWrite        = 'Modifie le serveur'
    HM_TileExportDesc  = 'Tout le matériel dans un classeur Excel.'
    HM_TileSnap        = "Captures d'images"
    HM_TileSnapDesc    = 'En direct ou à une date passée.'
    HM_TileStatusDesc  = 'En ligne ou hors ligne, caméra par caméra.'
    HM_TileReportDesc  = 'Bilan HTML prêt à envoyer au client.'
    HM_TileGroupDesc   = 'Classe les caméras par modèle.'
    HM_TileAlarmDesc   = 'Une alarme par caméra.'
    HS_Advice_CamNotResponding   = "vérifier l'alimentation PoE, le cable et le réseau de la caméra."
    HS_Advice_LicExpired         = 'prévenir le client : renouveler la licence ou le contrat sans attendre.'
    HS_Advice_LicExpiresSoon     = 'prévenir le client pour le renouvellement avant la date indiquée.'
    HS_Advice_LicNotLicensed     = 'activer ou acheter les licences manquantes (ces équipements ne fonctionneront pas).'
    HS_Advice_LicInGrace         = "activer les licences avant la fin de la période de grâce."
    HS_Advice_RetNoRecording     = "vérifier la règle d'enregistrement et l'espace disque du serveur."
    HS_Advice_RetShort           = "vérifier l'espace disque et la durée de conservation configurée."
    HS_Advice_RetStale           = "normal en détection de mouvement ; sinon vérifier la règle d'enregistrement."
    HS_Advice_SectionUnavailable = "vérifier les droits de l'utilisateur et que le serveur répond, puis relancer l'analyse."
    CV_Title           = 'Caméras'
    CV_Sub             = '{0} caméras - {1} hors ligne - données de {2}'
    CV_BtnExport       = 'Inventaire Excel'
    CV_BtnSnap         = 'Capturer la sélection'
    CV_BtnRefresh      = 'Actualiser'
    CV_FilterHint      = 'Filtrer : nom, modèle, IP...'
    CV_ChipAll         = 'Toutes ({0})'
    CV_ChipOffline     = 'Hors ligne ({0})'
    CV_ChipDisabled    = 'Désactivées ({0})'
    CV_ColName         = 'Caméra'
    CV_ColState        = 'État'
    CV_ColModel        = 'Modèle'
    CV_ColServer       = 'Serveur'
    CV_ColRetention    = 'Rétention'
    CV_StateOnline     = 'En ligne'
    CV_StateOffline    = 'Hors ligne'
    CV_StateDisabled   = 'Désactivée'
    CV_StateUnknown    = 'État inconnu'
    CV_DetailTitle     = 'Détails'
    CV_DetailNone      = 'Sélectionnez une caméra pour voir ses détails.'
    CV_Address         = 'Adresse IP'
    CV_FirstRec        = 'Premier enregistrement'
    CV_LastRec         = 'Dernier enregistrement'
    CV_NoRows          = 'Aucune caméra ne correspond au filtre.'
    CV_EmptyTitle      = 'Pas encore de données'
    CV_EmptyBody       = "Lancez l'analyse pour lister les caméras et leur état."
    EX_Title           = 'Exports et captures'
    EX_Sub             = 'Rapports, inventaires et captures : ces actions lisent le serveur sans rien modifier. Les fichiers vont dans le dossier de sortie.'
    EX_GroupReports    = 'Rapports et exports'
    EX_GroupSnaps      = "Captures d'images"
    EX_CaptureMode     = 'Mode de capture'
    CH_Title           = 'Modifications'
    CH_Sub             = 'Actions qui modifient la configuration du serveur : alarmes et groupes de caméras.'
    CH_Warn            = "Ces actions ÉCRIVENT dans la configuration du serveur Milestone. Une confirmation vous est demandée avant chaque modification."
    CH_SimOn           = "Mode essai actif : rien n'est envoyé au serveur, les actions affichent seulement ce qu'elles feraient (Paramètres > Sécurité)."
    CH_SimOff          = 'Mode essai désactivé : les modifications seront appliquées après votre confirmation. Pour les tester sans risque, activez le mode essai dans Paramètres > Sécurité.'
    TK_PanelTitle      = 'Tâches en cours'
    TK_PanelHint       = 'Vous pouvez continuer à travailler'
    TK_StateQueued     = 'En attente'
    TK_StateRunning    = 'En cours'
    TK_StateDone       = 'Terminé'
    TK_StateCancelled  = 'Annulé'
    TK_StateFailed     = 'Échec'
    TK_BtnOpen         = 'Ouvrir'
    # --- Lot 3 ---
    TK_TimeoutCancel     = "AVERTISSEMENT : Durée maximale de l'action atteinte ({0} min) : arrêt demandé."
    TK_TimeoutFailed     = 'Durée maximale dépassée ({0} min) : action arrêtée. Ce délai se regle dans les paramètres (taskTimeoutMinutes, 0 = illimité).'
    TK_HardStop          = "AVERTISSEMENT : '{0}' ne répondait plus a l'annulation depuis {1} s : arrêt forcé. Les actions suivantes continuent."
    SNAP_LogSkipped      = "  Ignorée : '{0}' ({1})"
    SNAP_LogSkippedTotal = '{0} camera(s) ignorée(s) (désactivées ou hors ligne).'
    SNAP_Disabled        = 'désactivée'
    SNAP_Offline         = 'hors ligne'
    SNAP_RecorderDown    = "serveur d'enregistrement sans réponse"
    SNAP_LogRecorderDown = "AVERTISSEMENT : Le serveur d'enregistrement '{0}' ne répond plus ({1} caméras sans image d'affilée) : ses autres caméras sont ignorées."
    EH_LogSnapCancelled  = 'AVERTISSEMENT : Captures annulées ({0}/{1} caméras traitées).'
    EH_LogTempLeft       = "AVERTISSEMENT : Le dossier temporaire n'a pas pu être supprimé : {0}. Supprimez-le manuellement (il peut contenir des mots de passe)."
    TK_BtnHide         = 'Masquer les tâches terminées'

    # ================================================================
    # V5.2 - BOITES DE DIALOGUE, AIDE DES PAGES, A PROPOS
    # ================================================================
    UI_Ok              = 'OK'
    UI_Cancel          = 'Annuler'
    UI_Yes             = 'Oui'
    UI_No              = 'Non'
    UI_Close           = 'Fermer'
    UI_Details         = 'Voir les détails'
    SF_BtnConfirm      = 'Modifier le serveur'
    SF_BtnGroupConfirm = 'Créer les {0} groupes'
    SF_BtnAlarmConfirm = 'Créer {0} alarme(s)'
    App_ConnectFailedSimple = "Impossible de se connecter au serveur Milestone. Vérifiez l'adresse du serveur, le réseau et les droits du compte."
    App_BtnRetry       = 'Réessayer'
    App_UpdateFailedSimple = "La mise à jour n'a pas pu être installée. L'outil continue avec la version actuelle."
    App_UnexpectedError = "Une erreur inattendue s'est produite. Les détails techniques sont enregistrés dans le journal."
    ST_SaveErrorSimple = "Les paramètres n'ont pas pu être enregistrés."
    EP_SaveErrorSimple = "Le préréglage n'a pas pu être enregistré."
    TK_BtnQuitAnyway   = "Quitter et interrompre l'action"
    TK_BtnKeepWorking  = 'Continuer'
    ST_BtnResetConfirm = 'Rétablir les valeurs par défaut'
    EP_BtnDeleteConfirm = 'Supprimer le préréglage'
    EP_BtnSaveConfirm  = 'Enregistrer'
    SC_BtnPrepareConfirm = 'Télécharger les modules'
    DG_BtnCreate       = 'Créer le pack'
    HM_PageHelp        = "Vue d'ensemble du serveur connecté : lancez l'analyse de santé, puis ouvrez une tâche courante."
    CV_PageHelp        = "Liste des caméras issue de la dernière analyse. Sélectionnez une caméra pour voir ses détails."
    MW_JournalHelp     = 'Messages de toutes les actions de la session, du plus ancien au plus récent.'
    MW_TipAnalyse      = "Analyse l'état de santé du parc, sans rien modifier (F5)"
    MW_TipSearch       = 'Filtrer : nom, modèle, IP... (Ctrl+F)'
    MW_TipSettings     = 'Paramètres (Ctrl+,)'
    MW_AutoHour        = 'Heure de la capture'
    MW_AutoMinute      = 'Minute de la capture'
    MW_AutoOutputDir   = 'Dossier de sortie'
    ST_Help            = 'Réglages enregistrés sur ce poste. Ils sont conservés lors des mises à jour.'
    ST_SecAbout        = 'À propos'
    AB_Version         = 'Milestone Toolkit - version {0}'
    AB_Author          = 'Auteur : Tony MATTINA'
    AB_License         = 'Licence MIT : logiciel libre, fourni sans garantie.'
    AB_BtnLogs         = 'Dossier des journaux'
    AB_BtnGitHub       = 'Page du projet sur GitHub'
    ST_TaskTimeout     = "Durée maximale d'une tâche (minutes, 0 = illimitée)"
    ST_TaskTimeoutHint = "Au-delà, la tâche est arrêtée pour ne pas bloquer la file d'attente. Entre 0 et 1440."
}

# --- Lot 1 ---
$script:T['SC_AppUpdateNoHash']     = "Mise à jour refusée : les notes de la release ne contiennent pas d'empreinte SHA256 (ligne 'sha256: ...'). Impossible de vérifier l'archive."
$script:T['SC_AppUpdateBadLayout']  = "Mise à jour refusée : l'archive ne contient pas les fichiers attendus de Milestone Toolkit ({0})."
$script:T['SC_AppUpdateCancelled']  = 'Fermeture annulée : la mise à jour préparée est abandonnée.'
$script:T['LN_ModuleOutOfRange']    = '{0} (version non testée, attendu {1})'
$script:T['Err_ExportCsv']          = 'ERREUR : échec de l''export CSV : {0}'

# --- Optim A ---
$script:T['LN_ModuleBelowRecommended'] = '{0} (version {1} recommandée)'
$script:T['GM_LogReadError']           = "ERREUR : lecture des caméras et des modèles impossible, aucun groupe modifié : {0}"
# --- Optim B ---
$script:T['ST_Parallelism']       = 'Caméras traitées en même temps (1 à 16)'
$script:T['ST_ParallelismHint']   = "Captures, statistiques et flux vidéo : plusieurs caméras sont interrogées en parallèle. 4 par défaut ; 1 = une par une (à utiliser si le serveur sature)."
$script:T['PAR_LogProgress']      = 'Progression : {0}/{1} ({2} %)'
$script:T['PAR_LogPartialErrors'] = 'AVERTISSEMENT : {0} : {1} erreur(s), détail dans le journal. Première : {2}'
$script:T['RS_LogRecWarnCam']     = "  AVERTISSEMENT : Stats enregistrement '{0}' : {1}"
$script:T['RS_LogMotWarnCam']     = "  AVERTISSEMENT : Stats mouvement '{0}' : {1}"
$script:T['RS_LogSummary']        = 'Terminé : {0} caméra(s) analysée(s) sur {1}.'
