# Tout ce que MilestonePSTools permet de faire

> Aide-mémoire tenu à jour pour faire évoluer Milestone Toolkit. Sources : dépôt officiel
> https://github.com/milestonesys/MilestonePSTools (commit `a1e6d60`, 03/11/2026, branche 25.2) et sa
> documentation (`docs/commands/en-US`, une page par commande). Complète `MilestonePSTools-changelog.md`
> (historique des versions). Le module compte **291 commandes**, classées ci-dessous par domaine.

## À savoir sur le dépôt officiel

- **Licence Apache 2.0** : on peut s'inspirer du code et des scripts d'exemple, et même en reprendre, à condition de conserver la mention de licence et de copyright d'origine dans les fichiers repris. Rien ne nous oblige à utiliser la même licence (Milestone Toolkit reste sous MIT).
- **Code** : `MilestonePSTools/Public` (commandes écrites en PowerShell) et `src/MilestonePSTools` (commandes C#). Bonne source pour comprendre le comportement exact d'une commande.
- **Exemples officiels** utiles pour nous : `docs/scripts/Group-CamerasByModel.ps1` (comme notre action « groupes par modèle »), `savecamerareport.ps1`, `get-vmsalarmreport.ps1`, `get-snapshotcomparison.ps1` (comparer deux images pour repérer une caméra déplacée ou masquée), `Rename-VmsHardwareTree.ps1`, `ReplaceUnknownHardwareDrivers.ps1`, `Set-AdaptiveStreaming.ps1`, `Get-VmsSequenceInfo.ps1`, et le guide `automation-with-task-scheduler.md` (rapports planifiés).
- **Vocabulaire officiel** (`CONTEXT.md`) : *Hardware* = le boîtier réseau (une adresse IP) ; *Device* = un canal de ce boîtier (caméra, micro, haut-parleur, métadonnées, entrée/sortie) ; *Site* = toute l'installation ; « hors ligne » est ambigu (boîtier injoignable **ou** caméra qui ne transmet pas) : toujours préciser lequel.
- **Paramètres utiles confirmés** : `Get-Snapshot -LiveTimeoutMS` (délai en direct) ; `Get-VmsCameraReport -IncludeSnapshots -SnapshotHeight -SnapshotTimeoutMS -IncludeRecordingStats -IncludeRetentionInfo -IncludePlainTextPasswords -RecordingServer -EnableFilter` ; `Get-ItemState -Timeout` (25.2.38+) ; `Get-CurrentDeviceStatus -RunspacePool -AsHashTable`.

## Ce que l'outil utilise déjà

Connexion (`Connect-ManagementServer`), caméras et matériel (`Get-VmsCamera`, `Get-VmsHardware`, `Get-VmsRecordingServer`, `Get-VmsManagementServer`), état (`Get-ItemState`), rapport caméras (`Get-VmsCameraReport`, `Get-VmsCameraStream`), enregistrements (`Get-PlaybackInfo`, `Get-CameraRecordingStats`, `Get-VideoDeviceStatistics`), images (`Get-Snapshot`), licences (`Get-VmsLicensedProducts`, `Get-VmsLicenseDetails`), PTZ (`Invoke-PtzPreset`, via l'action PTZ), groupes (`*-VmsDeviceGroup*`), alarmes (`*-VmsAlarmDefinition`).

## Possibilités par domaine, et idées pour Milestone Toolkit

| Domaine | Commandes principales | Ce que cela permettrait dans l'outil |
|---|---|---|
| **Santé et supervision** | `Get-VmsDeviceStatus`, `Get-CurrentDeviceStatus`, `Get-ItemState`, `Get-VideoDeviceStatistics`, `Get-WhoIsOnline`, `Test-VmsConnection` | État détaillé par caméra **directement auprès du serveur d'enregistrement** (enregistre ? mouvement ? erreur de flux ? « boîtier injoignable » vs « caméra sans image ») ; liste des utilisateurs connectés |
| **Journaux du VMS** | `Get-VmsLog` (types de journaux, `-StartTime`, `-Minutes`, `-Tail`) | **Nouvelle page « Événements »** : erreurs système et journal d'audit (qui a changé quoi) des dernières 24 h dans le rapport client |
| **Alarmes et événements** | `Get-AlarmLine`, `Get-AlarmStatistics`, `Update-AlarmLine`, `Get-EventLine`, `Send-Alarm`, `Trace-Events`, `*-GenericEvent`, `*-UserDefinedEvent`, `Send-UserDefinedEvent` | Rapport des alarmes (nombre par état, alarmes non traitées), **acquittement/clôture en masse**, test d'une règle en déclenchant un événement utilisateur |
| **Enregistrements et rétention** | `Get-PlaybackInfo`, `Test-Playback`, `Get-SequenceData`, `Get-CameraRecordingStats`, `Get-VmsStorage`, `Get-VmsStorageRetention`, `Get-VmsArchiveStorage`, `Set-VmsDeviceStorage` | **Contrôle de conformité** : « chaque caméra a-t-elle bien N jours d'images ? » ; trous d'enregistrement sur une période ; vue des stockages et archives par serveur |
| **Preuves vidéo** | `Get/Add/Copy/Update/Remove-EvidenceLock`, `*-Bookmark`, `Start-Export` | Liste des verrouillages de preuve qui empêchent la suppression ; **export vidéo** d'une plage horaire pour une réquisition |
| **Images** | `Get-Snapshot`, `ConvertFrom-Snapshot`, `Resize-Image`, exemple `get-snapshotcomparison.ps1` | **Détection de caméra déplacée/masquée/floue** par comparaison avec une image de référence |
| **Matériel** | `Get/Set/Add/Remove/Move-VmsHardware`, `Get-VmsHardwarePassword`, `Get/Set-VmsHardwareDriver`, `Start-VmsHardwareScan`, `Export-VmsHardware`, `Import-VmsHardware`, `Get/Set-HardwareSetting` | Inventaire officiel CSV/Excel (alternative à notre export), **ajout en masse de caméras depuis un tableur**, changement de mot de passe des caméras, déplacement entre serveurs, détection des pilotes inconnus |
| **Réglages des équipements** | `Get/Set-VmsCameraStream`, `Get/Set-VmsDeviceGeneralSetting`, `Get/Set-VmsDeviceStreamSetting`, `Get/Set-VmsCameraMotion`, `Get/Set-VmsDeviceEvent`, `Set-VmsCamera`, `Set-VmsDevice` | **Audit de cohérence** (codec, résolution, images/s, détection de mouvement par modèle) ; corrections en masse (avec confirmation et mode essai) |
| **Groupes** | `*-VmsDeviceGroup*`, `Resolve/Join/Split-VmsDeviceGroupPath` | Groupes par serveur, par site, par emplacement, en plus des groupes par modèle |
| **Vues Smart Client** | `*-VmsView`, `*-VmsViewGroup`, `Export/Import-VmsViewGroup`, `Get/Set-VmsViewGroupAcl` | Générer automatiquement des vues (ex. une vue par groupe) ; sauvegarder/restaurer les vues |
| **Rôles et sécurité** | `*-VmsRole*`, `Get/Set-VmsRoleOverallSecurity`, `Get/Set-DeviceAcl`, `Export/Import-VmsRole`, `*-VmsBasicUser*`, `*-VmsLoginProvider*` | **Audit des droits** : qui a accès à quoi, comptes basiques inutilisés ; sauvegarde des rôles |
| **Règles et notifications** | `*-VmsRule`, `Export/Import-VmsRule`, `*-VmsWebhook` | Sauvegarde/restauration des règles ; webhooks pour prévenir un outil externe |
| **Profils Smart Client** | `*-VmsClientProfile*`, `Export/Import-VmsClientProfile` | Sauvegarde et harmonisation des profils clients |
| **Licences** | `Get-VmsLicenseOverview`, `Get-VmsLicenseDetails`, `Get-VmsLicensedProducts`, `Get-VmsSystemLicense`, `Test-VmsLicensedFeature`, `Export-VmsLicenseRequest`, `Import-VmsLicense`, `Invoke-VmsLicenseActivation` | Vue licences en une commande (`Get-VmsLicenseOverview`) ; masquer les actions non licenciées (`Test-VmsLicensedFeature`) |
| **Basculement (failover)** | `*-VmsFailoverGroup`, `*-VmsFailoverRecorder`, `Set-VmsRecordingServer` | Contrôle santé : chaque serveur d'enregistrement a-t-il un secours ? |
| **Restrictions vidéo** | `*-VmsRestrictedMedia`, `Start/Stop-VmsRestrictedLiveMode` | Liste des restrictions actives (protection de la vie privée) |
| **LPR (plaques)** | `*-VmsLprMatchList*`, `Import-VmsLprMatchList`, `Get-VmsLprEvent` | Import de listes de plaques depuis Excel ; rapport des lectures |
| **Métadonnées** | `Get-VmsMetadataRecord`, `Get-VmsMetadataLiveRecord` | Données d'analyse vidéo (cas avancés) |
| **Infos du site** | `Get/Set/Clear-VmsSiteInfo`, `Get-VmsSite`, `Select-VmsSite` | Fiche du site (adresse, contacts) dans le rapport client ; **multi-sites** (architecture fédérée, `Connect-Vms -IncludeChildSites`) |
| **Connexion** | `Connect-Vms`, `Save/Get/Remove-VmsConnectionProfile`, `Get-VmsToken`, `Get-LoginSettings` | Profils de connexion enregistrés par client |
| **Serveur (sur la machine Milestone)** | `Get-ManagementServerConfig`, `Get-RecorderConfig`, `Get-VmsConnectionString`, `Set-XProtectCertificate`, `Invoke-ServerConfigurator`, `Install-StableFPS`, `Get-MobileServerInfo` | Diagnostic local quand l'outil tourne **sur** le serveur (certificats, configuration) |
| **Accès bas niveau** | `Get/Set-ConfigurationItem`, `Find-ConfigurationItem`, `Invoke-Method`, `Get-VmsVideoOSItem`, `Find-VmsVideoOSItem`, `Send-MipMessage`, `Get-IServerCommandService` | Tout ce qui n'a pas de commande dédiée (à réserver aux cas particuliers) |
| **À ne pas utiliser** | `Get/Set-CameraSetting`, `*-Stream`, `Get/Set-OverallSecurity` et autres commandes « Deprecated » ; `Select-Camera` / `Select-VideoOSItem` (boîte de dialogue, interdite hors session interactive, donc dans notre moteur d'arrière-plan) | — |

## Idées classées pour la suite (à discuter)

1. **État détaillé des caméras** via `Get-VmsDeviceStatus` : distingue « boîtier injoignable » et « caméra sans image », sait si la caméra enregistre. Très utile en maintenance.
2. **Contrôle de conformité de la rétention** : jours d'images réellement disponibles vs exigés, avec les *Evidence Locks* pris en compte (25.2.61).
3. **Journaux et alarmes dans le rapport client** (`Get-VmsLog`, `Get-AlarmStatistics`).
4. **Détection de caméra déplacée ou masquée** par comparaison d'images (exemple officiel).
5. **Audit de cohérence des flux** (codec, résolution, images/s par modèle) et des droits (rôles).
6. **Sauvegarde de configuration** : rôles, règles, vues, profils clients en JSON, avant une intervention.
7. **Ajout de caméras en masse** depuis un tableur (`Import-VmsHardware`), avec mode essai.
8. **Multi-sites** pour les architectures fédérées.
9. **Rapports planifiés** (guide officiel « automation with task scheduler »).

## Annexe : liste complète des commandes (résumé officiel, en anglais)

| Commande | Résumé |
|---|---|
| `Add-Bookmark` | Adds a new bookmark to the timeline for a given device. |
| `Add-EvidenceLock` | Adds a new evidence lock record. |
| `Add-GenericEvent` | Adds a new Generic Event to the system configuration |
| `Add-RegisteredService` | Adds a new entry to the list of registered services on the connected Milestone XProtect VMS. |
| `Add-Stream` | Deprecated. Use Get-VmsCameraStream and Set-VmsCameraStream instead. |
| `Add-UserDefinedEvent` | Adds a new User-defined Event to the system configuration |
| `Add-VmsArchiveStorage` | Adds a new Archive Storage configuration to an existing live recording storage configuration. |
| `Add-VmsDeviceGroupMember` | Add one or more devices to a device group. |
| `Add-VmsFailoverRecorder` | Adds a failover recording server to an existing failover group. |
| `Add-VmsHardware` | Adds a new hardware device, typically a camera, to a Milestone XProtect Recording Server. |
| `Add-VmsLoginProviderClaim` | Add registered claims which will be used to map users with the desired privileges. |
| `Add-VmsLprMatchListEntry` | Adds or updates a registration number with optional custom fields on an LPR match list. |
| `Add-VmsRoleClaim` | Adds the name of a registered claim with a given value to one or more roles. |
| `Add-VmsRoleMember` | Adds a user or group to the specified role. |
| `Add-VmsStorage` | Adds a new live Recording Storage configuration to a Recording Server |
| `Assert-VmsLicensedFeature` | Returns an error if the specified feature is not licensed on the current VMS. |
| `Assert-VmsRequirementsMet` | Returns an error if any custom "[RequiresVms*] attribute present on the calling function fails validation. |
| `Clear-VmsCache` | Clears any cached VMS configuration in the current PowerShell session. |
| `Clear-VmsLprMatchList` | Clear all registration numbers from one or more match lists. |
| `Clear-VmsSiteInfo` | Clears all site information properties. |
| `Clear-VmsView` | Clears all cameras or other view items from one or more XProtect Smart Client views. |
| `Connect-ManagementServer` | Connects to a Milestone XProtect VMS Management Server. |
| `Connect-Vms` | Connects to a Milestone XProtect Management Server. |
| `ConvertFrom-ConfigurationApiProperties` | Converts a complex Milestone Configuration API propery collection into a hashtable |
| `ConvertFrom-ConfigurationItem` | Converts a generic Configuration API item to the strongly-typed version of that object type. |
| `ConvertFrom-GisPoint` | Converts Milestone's internal representation of a GPS coordinate to a [System.Device.Location.GeoCoordinate] object. |
| `ConvertFrom-Snapshot` | Converts from the output provided by Get-Snapshot to a [System.Drawing.Image] object. |
| `ConvertTo-GisPoint` | Translates coordinates to a Milestone GisPoint value suitable for updating GPS coordinates on a Milestone device. |
| `Copy-EvidenceLock` | Copies an existing Evidence Lock by creating a new Evidence Lock record with the same parameters. |
| `Copy-VmsClientProfile` | Creates a copy of an existing client profile with the specified name and description. |
| `Copy-VmsRole` | Creates a new role based on an existing role. |
| `Copy-VmsView` | Copies one or more XProtect Smart Client views to a destination view group. |
| `Copy-VmsViewGroup` | Copies one or more XProtect Smart Client view groups. |
| `Disconnect-ManagementServer` | Disconnects from all Milestone XProtect Management Servers currently logged into. |
| `Disconnect-Vms` | Disconnects the current VMS logon session(s). |
| `Export-VmsClientProfile` | Exports one or more smart client profiles to a JSON file. |
| `Export-VmsHardware` | Exports hardware device information from an XProtect VMS to either CSV or Excel format. |
| `Export-VmsLicenseRequest` | Exports a Milestone XProtect VMS license request file. |
| `Export-VmsRole` | Exports one or more roles to a JSON file. |
| `Export-VmsRule` | Exports the specified rule(s) into a simplified and portable JSON format. |
| `Export-VmsViewGroup` | Exports an XProtect Smart Client view group and all contents to a JSON file. |
| `Find-ConfigurationItem` | Quickly finds configuration items matching a specified Name, ItemType and Properties filters |
| `Find-VmsVideoOSItem` | Find items in the system configuration based on the provided search text and optional filters. |
| `Find-XProtectDevice` | Finds devices and provides the names of the parent hardware and recording server to help quickly locate devices by name. |
| `Get-AlarmLine` | Gets Alarms from the Event Server |
| `Get-AlarmStatistics` | Gets alarm statistics from the Event Server which provides the number of alarms in each state. |
| `Get-BankTable` | Enumerates Path for media database tables created by a Recording Server. |
| `Get-Bookmark` | Gets one or more bookmarks based on the supplied parameters |
| `Get-CameraRecordingStats` | Get statistics on the recordings of one or more cameras including the number of recording or motion sequence, the amount of time in the given time period with r |
| `Get-CameraSetting` | Deprecated. Use `Get-VmsCameraGeneralSetting` and `Get-VmsCameraStream` instead. |
| `Get-ConfigurationItem` | Gets a ConfigurationItem object |
| `Get-ConfigurationItemProperty` | Gets the value of a given ConfigurationItem property by key |
| `Get-CurrentDeviceStatus` | Gets the current device status of all devices of the desired type from one or more recording servers |
| `Get-DeviceAcl` | Gets the device permissions associated with the specified role. |
| `Get-EventLine` | Gets Events from the Event Server |
| `Get-EvidenceLock` | Gets evidence lock records matching the specified parameters. |
| `Get-GenericEvent` | Gets Generic Events from the currently connected XProtect VMS site. |
| `Get-GenericEventDataSource` | Gets Generic Event Data Sources from the currently connected XProtect VMS site. |
| `Get-HardwareSetting` | Gets the settings for specified IP hardware. |
| `Get-IAlarmClient` | Gets a working IAlarmClient for making direct calls to the Event Server. |
| `Get-IConfigurationService` | Gets an instance of an IConfigurationService WCF client. |
| `Get-IServerCommandService` | Gets an instance of a ServerCommandService client. |
| `Get-InputSetting` | Gets the settings for specified input. |
| `Get-ItemState` | Gets the ItemState of all known items in the site |
| `Get-Kind` | Gets the display name and category of a Kind by Guid, or lists all known Kinds from VideoOS.Platform.Kind |
| `Get-LoginSettings` | Gets list of MIP SDK Login Settings for debugging purposes. |
| `Get-ManagementServerConfig` | Gets general information from the Management Server configuration file. |
| `Get-MetadataSetting` | Gets the general or stream settings for specified metadata. |
| `Get-MethodInfo` | Gets MethodId's and their display names along with the TranslationId value to lookup language-specific display names. |
| `Get-MicrophoneSetting` | Gets the general or stream settings for specified microphone. |
| `Get-MipMessageIdList` | Gets a list of all known MessageIds |
| `Get-MobileServerInfo` | Gets details about the local Milestone XProtect Mobile Server installation. |
| `Get-OutputSetting` | Gets the settings for specified output. |
| `Get-OverallSecurity` | Deprecated. Use `Get-VmsRoleOverallSecurity` and `Set-VmsRoleOverallSecurity` instead. |
| `Get-PlatformItem` | Gets a VideoOS.Platform.Item object representing a configuration item |
| `Get-PlaybackInfo` | Gets the UTC timestamp of the first and last record in the media database for a device. |
| `Get-RecorderConfig` | Gets general information from the Recording Server configuration file. |
| `Get-RecorderStatusService2` | Gets a RecorderStatusService2 class for directly interacting with the RecorderStatusService2 api. |
| `Get-RegisteredService` | Gets a list of matching registered service records. |
| `Get-SequenceData` | Get sequence data defining the start and end time of a motion or recording sequence. |
| `Get-Snapshot` | Gets live or recorded still images from a camera connected to a Milestone VMS. |
| `Get-SpeakerSetting` | Gets the settings for specified speaker. |
| `Get-Stream` | Deprecated. Use `Get-VmsCameraStream` and `Set-VmsCameraStream` instead. |
| `Get-StreamProperties` | Get a list of configuration properties from the designated camera stream |
| `Get-Translations` | Gets a translation table mapping internal property keys or guids to a language-specific display name |
| `Get-UserDefinedEvent` | Gets User-defined Events from the currently connected XProtect VMS site. |
| `Get-VideoDeviceStatistics` | Gets the camera device statistics including used storage space, and the properties of each video stream being retrieved from the camera |
| `Get-VideoSource` | Gets a MIP SDK VideoSource object for a given camera which can be used to navigate the media database to retrieve images |
| `Get-VmsAlarmDefinition` | Gets alarm definitions from the Event Server. |
| `Get-VmsArchiveStorage` | Gets the ArchiveStorage objects representing the children of a given live storage configuration. |
| `Get-VmsBasicUser` | Gets VMS basic user entries. |
| `Get-VmsBasicUserClaim` | Gets the claims associated with an external user's login provider. |
| `Get-VmsCamera` | Gets the matching camera records from the Milestone XProtect Management Server. |
| `Get-VmsCameraMotion` | Gets the motion detection settings for one or more cameras. |
| `Get-VmsCameraReport` | Gets a detailed report at the camera device level for all cameras added to the current Milestone XProtect VMS site. |
| `Get-VmsCameraStream` | Gets stream configuration information for the specified camera(s). |
| `Get-VmsClientProfile` | Gets smart client profiles defined in on the VMS. |
| `Get-VmsClientProfileAttributes` | Gets the attributes for the specified smart client profile. |
| `Get-VmsConnectionProfile` | Gets the saved VMS connection profile, or all saved VMS connection profiles. |
| `Get-VmsConnectionString` | Gets the Management Server's SQL connection string from the registry. |
| `Get-VmsDevice` | Gets the matching device records from the Milestone XProtect Management Server. |
| `Get-VmsDeviceEvent` | Get device events associated with Hardware, Camera, Microphone, Speaker, Metadata, Input, and Output devices. |
| `Get-VmsDeviceGeneralSetting` | Gets the general settings for one or more devices. |
| `Get-VmsDeviceGroup` | Gets the device groups matching the specified criteria. |
| `Get-VmsDeviceGroupMember` | Gets all member devices of the specified device group. |
| `Get-VmsDeviceStatus` | Gets the current device status for any streaming device directly from the recording server. |
| `Get-VmsDeviceStreamSetting` | Gets the stream settings for one or more devices. |
| `Get-VmsFailoverGroup` | Gets one or more failover groups. |
| `Get-VmsFailoverRecorder` | Gets one or more matching failover recording servers from the VMS. |
| `Get-VmsHardware` | Gets existing Hardware devices added to recording servers on the currently connected management server. |
| `Get-VmsHardwareDriver` | Gets the HardwareDriver associated with an existing Hardware object, or all HardwareDrivers available on a recording server. |
| `Get-VmsHardwarePassword` | Gets the password used by the VMS to authenticate with the hardware. |
| `Get-VmsIServiceRegistrationService` | Gets an instance of an IServiceRegistrationService WCF client. |
| `Get-VmsInput` | Gets input devices from the currently connected XProtect VMS site. |
| `Get-VmsLicenseDetails` | Gets the license details of the connected site. |
| `Get-VmsLicenseInfo` | Returns basic license information. |
| `Get-VmsLicenseOverview` | Gets a license overview of the connected site. |
| `Get-VmsLicensedProducts` | Gets the licensed proects of the connected site. |
| `Get-VmsLog` | Gets log records from the Milestone XProtect Log Server. |
| `Get-VmsLoginProvider` | Gets the configured external login provider(s). |
| `Get-VmsLoginProviderClaim` | Gets the registered claims associated with the specified login provider. |
| `Get-VmsLprEvent` | Get matching LPR detection event records. |
| `Get-VmsLprMatchList` | Gets the matching LPR match list(s). |
| `Get-VmsLprMatchListEntry` | Get matching registration numbers from one or more match lists. |
| `Get-VmsManagementServer` | Gets the Management Server for the currently selected site. |
| `Get-VmsMetadata` | Gets metadata devices from the currently connected XProtect VMS site. |
| `Get-VmsMetadataLiveRecord` | Gets one or more records from a live metadata device stream. |
| `Get-VmsMetadataRecord` | Gets one or more records from a metadata device. |
| `Get-VmsMicrophone` | Gets microphone devices from the currently connected XProtect VMS site. |
| `Get-VmsModuleConfig` | Gets an object representing the MilestonePSTools module settings. |
| `Get-VmsOpenIdConfig` | Gets the OpenID Connect configuration document from the current site, or specified URI. |
| `Get-VmsOutput` | Gets output devices from the currently connected XProtect VMS site. |
| `Get-VmsParentItem` | Gets the parent item associated with the ParentItemPath property of an item. |
| `Get-VmsRecordingServer` | Gets one or more matching recording servers from the VMS. |
| `Get-VmsRestrictedMedia` | Gets live and playback video restriction entries. |
| `Get-VmsRole` | Gets one or more of the roles already configured in the VMS. |
| `Get-VmsRoleClaim` | Gets the claim names and values added to the specified role(s). |
| `Get-VmsRoleMember` | Gets the members of the specified VMS role. |
| `Get-VmsRoleOverallSecurity` | Gets the overall security settings per security namespace for a role. |
| `Get-VmsRule` | Get existing rules configured on the VMS. |
| `Get-VmsSite` | Gets a `VideoOS.Platform.Item` object representing a Milestone XProtect management server. |
| `Get-VmsSiteInfo` | Gets one or more site information fields. |
| `Get-VmsSpeaker` | Gets speaker devices from the currently connected XProtect VMS site. |
| `Get-VmsStorage` | Gets the Storage objects representing the live recording storages on Milestone XProtect recording servers |
| `Get-VmsStorageRetention` | Gets a [timespan] representing the configured storage retention for the specified storage. |
| `Get-VmsSystemLicense` | Gets a SystemLicense object representing the licensed product for the current site and the feature flags for licensed features. |
| `Get-VmsToken` | Gets the current token issued by the Management Server to this PowerShell session. |
| `Get-VmsTrustedIssuer` | Gets one or more TrustedIssuer records from the current Milestone XProtect VMS. |
| `Get-VmsVideoOSItem` | Gets `[VideoOS.Platform.Item]` objects of the specified Kind. |
| `Get-VmsView` | Gets one or more views which are typically defined in XProtect Smart Client. |
| `Get-VmsViewGroup` | Gets one or more top-level or child view groups as seen in XProtect Smart Client. |
| `Get-VmsViewGroupAcl` | Gets the security permissions for one or more roles on a given XProtect Smart Client view group. |
| `Get-VmsVmoClient` | Gets a Milestone VMO Client used to access and configure a management server. |
| `Get-VmsWebhook` | Get existing webhooks from a Milestone XProtect VMS by Name, or configuration item path. |
| `Get-WhoIsOnline` | Gets the response to the MIP message 'MessageCommunication.WhoAreOnlineRequest' |
| `Import-VmsClientProfile` | Imports one or more smart client profiles from a json-formatted file on disk. |
| `Import-VmsHardware` | Imports cameras and other hardware from either a CSV file or an Excel file and adds them to an XProtect recording server. |
| `Import-VmsLicense` | Imports a Milestone XProtect VMS initial license file or activated license file. |
| `Import-VmsLprMatchList` | Create or update LPR match lists by importing data from a CSV file. |
| `Import-VmsRole` | Imports one or more roles from a json-formatted file on disk. |
| `Import-VmsRule` | Imports rules that have been exported using Export-VmsRule. |
| `Import-VmsViewGroup` | Exports an XProtect Smart Client view group and all contents to a JSON file. |
| `Install-StableFPS` | Install the StableFPS driver on a Recording Server |
| `Invoke-Method` | Invokes a method or command on a given ConfigurationItem |
| `Invoke-ServerConfigurator` | Invokes the Milestone Server Configurator utility using command-line arguments |
| `Invoke-VmsLicenseActivation` | Perform an online license activation using My Milestone credentials. |
| `Join-VmsDeviceGroupPath` | Joins an array of strings into a valid device group path with escaped forward-slashes as needed. |
| `Move-VmsHardware` | Moves hardware to a new destination recording server and storage profile. |
| `New-Alarm` | Generates a partially filled Alarm object to be sent using Send-Alarm. |
| `New-AlarmCondition` | Creates a new filter condition to specify which alarms should be returned in a query using Get-AlarmLines. |
| `New-AlarmOrder` | Creates a new OrderBy object which is used when working with and filtering alarms. |
| `New-VmsAlarmDefinition` | Creates a new alarm definition. |
| `New-VmsBasicUser` | Creates a new Milestone basic user with the specified username and password. |
| `New-VmsClientProfile` | Creates a new smart client profile as an identical copy of the default smart client profile. |
| `New-VmsDeviceGroup` | Creates a new device group. |
| `New-VmsFailoverGroup` | Creates a new failover group in the current Milestone XProtect VMS site. |
| `New-VmsLoginProvider` | Adds a new external login provider to enable authentication by an external identity provider. |
| `New-VmsLprMatchList` | Creates a new LPR match list. |
| `New-VmsRestrictedMedia` | Create a new video playback restriction for one or more devices. |
| `New-VmsRole` | Creates a new role on the connected VMS. |
| `New-VmsRule` | Creates a new rule with the provided name and properties. |
| `New-VmsTrustedIssuer` | Creates a new Trusted Issuer on the current Milestone XProtect VMS. |
| `New-VmsView` | Creates a new view as a child item of the specified XProtect Smart Client view group. |
| `New-VmsViewGroup` | Creates a new top-level or child view group for XProtect Smart Client. |
| `New-VmsWebhook` | Create a new webhook on a Milestone XProtect VMS. |
| `Remove-Bookmark` | Removes / deletes a bookmark |
| `Remove-EvidenceLock` | Removes an evidence lock record which makes it possible for previously-protected recordings to be deleted. |
| `Remove-GenericEvent` | Removes Generic Events from the currently connected XProtect VMS site. |
| `Remove-RegisteredService` | Removes a registered service entry from a Milestone XProtect VMS. |
| `Remove-Stream` | Deprecated. Use `Get-VmsCameraStream` and `Set-VmsCameraStream` instead. |
| `Remove-UserDefinedEvent` | Removes a User-defined Event from the system. |
| `Remove-VmsAlarmDefinition` | Removes one or more alarm definitions. |
| `Remove-VmsArchiveStorage` | Removes a Milestone XProtect recording server archive storage configuration |
| `Remove-VmsBasicUser` | Removes the specified basic user(s). |
| `Remove-VmsClientProfile` | Removes an existing smart client profile. |
| `Remove-VmsConnectionProfile` | Removes the named connection profile, or all connection profiles. |
| `Remove-VmsDeviceGroup` | Deletes a device group and the underlying hierarchy of devices and subgroups. |
| `Remove-VmsDeviceGroupMember` | Removes one or more device group members from the specifies device group. |
| `Remove-VmsFailoverGroup` | Removes an existing failover group from the current Milestone XProtect VMS site. |
| `Remove-VmsFailoverRecorder` | Removes a failover recorder from the specified failover group. |
| `Remove-VmsHardware` | Removes a Milestone XProtect VMS hardware device and all child devices. |
| `Remove-VmsLoginProvider` | Removes an external login provider from the VMS. |
| `Remove-VmsLoginProviderClaim` | Removes one, or all registered claims from the specified login provider. |
| `Remove-VmsLprMatchList` | Removes an existing LPR match list. |
| `Remove-VmsLprMatchListEntry` | Removes one or more registration numbers from an LPR match list. |
| `Remove-VmsRestrictedMedia` | Removes an existing live, or recorded media restriction. |
| `Remove-VmsRole` | Removes the specified role from the management server. |
| `Remove-VmsRoleClaim` | Removes one or more claims from the specified role. |
| `Remove-VmsRoleMember` | Removes a member from a VMS role. |
| `Remove-VmsRule` | Removes an existing rule. |
| `Remove-VmsStorage` | Removes a Milestone XProtect recording server storage configuration and all of the child archive storages if present |
| `Remove-VmsTrustedIssuer` | Removes an existing TrustedIssuer record. |
| `Remove-VmsView` | Removes one or more XProtect Smart Client views. |
| `Remove-VmsViewGroup` | Removes one or more XProtect Smart Client view groups. |
| `Remove-VmsWebhook` | Removes an existing webhook from a Milestone XProtect VMS. |
| `Resize-Image` | Resizes a [System.Drawing.Image] object to the given height with the same aspect ratio. |
| `Resolve-VmsDeviceGroupPath` | Returns a string representing the device group path in a way MilestonePSTools understands. |
| `Save-VmsConnectionProfile` | Saves the current VMS logon information to a connection profile with the specified name. |
| `Select-Camera` | Offers a UI dialog for selecting items, similar to the item selection interface in Management Client. |
| `Select-VideoOSItem` | Offers a UI dialog for selecting items, similar to the item selection interface in Management Client. |
| `Select-VmsSite` | Selects a Management Server "site" to perform further commands against. |
| `Send-Alarm` | Sends a new Alarm object to the Event Server. |
| `Send-GenericEvent` | Sends a TCP or UDP message to the Event Server to trigger a Generic Event |
| `Send-MipMessage` | Sends a custom MIP message and optionally awaits the response. |
| `Send-UserDefinedEvent` | Triggers a User-defined Event. |
| `Set-CameraSetting` | Deprecated. Use `Set-VmsCameraGeneralSetting` and `Set-VmsCameraStream` instead. |
| `Set-ConfigurationItem` | Store the updated ConfigurationItem including all properties and any filled childItems with Category=ChildItem |
| `Set-ConfigurationItemProperty` | Sets the value of a given ConfigurationItem property by key |
| `Set-DeviceAcl` | Applies the specified device permissions. |
| `Set-HardwareSetting` | Sets the hardware settings for the specified Hardware. |
| `Set-InputSetting` | Sets a general setting for an input based on the setting name/key. |
| `Set-MetadataSetting` | Sets a general or stream setting for a metadata based on the setting name/key. |
| `Set-MicrophoneSetting` | Sets a general or stream setting for a microphone based on the setting name/key. |
| `Set-OutputSetting` | Sets a general setting for an output based on the setting name/key. |
| `Set-OverallSecurity` | Deprecated. Use `Get-VmsRoleOverallSecurity` and `Set-VmsRoleOverallSecurity`. |
| `Set-SpeakerSetting` | Sets a general setting for a speaker based on the setting name/key. |
| `Set-Stream` | Deprecated. Use `Get-VmsCameraStream` and `Set-VmsCameraStream` instead. |
| `Set-VmsAlarmDefinition` | Sets one or more properties of an existing alarm definition. |
| `Set-VmsBasicUser` | Sets the specifies properties on a basic user account. |
| `Set-VmsCamera` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsCameraMotion` | Sets motion detection settings for one or more cameras. |
| `Set-VmsCameraStream` | Sets properties of one or more video stream. |
| `Set-VmsClientProfile` | Updates the name, description, or priority of an existing smart client profile. |
| `Set-VmsClientProfileAttributes` | Updates a smart client profile with the provided attributes for one or more namespaces. |
| `Set-VmsConnectionString` | Sets the SQL connection string for the specified VMS component. |
| `Set-VmsDevice` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsDeviceEvent` | Used to enable, disable, or modify device events provided by hardware added to a recording server. |
| `Set-VmsDeviceGeneralSetting` | Sets one or more general settings for any device type. |
| `Set-VmsDeviceGroup` | Sets the name or description property of the specified device group. |
| `Set-VmsDeviceStorage` | Set the target storage configuration for a device in XProtect. |
| `Set-VmsDeviceStreamSetting` | Sets one or more stream settings for any device type. |
| `Set-VmsFailoverGroup` | Updates the settings of the specifies failover group. |
| `Set-VmsFailoverRecorder` | Updates the settings of a failover recording server. |
| `Set-VmsHardware` | Updates one or more properties of a hardware device. |
| `Set-VmsHardwareDriver` | Sets the hardware driver to use for an existing hardware device. |
| `Set-VmsInput` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsLicense` | Sets the Milestone XProtect VMS software license code to a new software license code. |
| `Set-VmsLoginProvider` | Sets the specified properties of an existing external login provider. |
| `Set-VmsLoginProviderClaim` | Sets the name or display name of an existing registered claim on a login provider. |
| `Set-VmsLprMatchList` | Sets the basic name and trigger event properties for an LPR match list. |
| `Set-VmsMetadata` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsMicrophone` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsModuleConfig` | Used to change MilestonePSTools module settings. |
| `Set-VmsOutput` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsRecordingServer` | Sets properties of one or more recording servers. |
| `Set-VmsRestrictedMedia` | Updates properties of an existing media restriction. |
| `Set-VmsRole` | Sets properties of an existing VMS role. |
| `Set-VmsRoleOverallSecurity` | Sets the overall security permissions for the given Role and SecurityNamespace. |
| `Set-VmsRule` | Sets one or more properties of an existing VMS rule. |
| `Set-VmsSiteInfo` | Sets the value for one Site Information property such as name, address, or administrator contact number. |
| `Set-VmsSpeaker` | Sets one or more configuration properties for the specified device(s). |
| `Set-VmsView` | Sets properties of an existing XProtect Smart Client view. |
| `Set-VmsViewGroup` | Sets properties of an existing XProtect Smart Client view group. |
| `Set-VmsViewGroupAcl` | Sets the security permissions for one or more XProtect Smart Client view groups. |
| `Set-VmsWebhook` | Updates the settings of an existing webhook on a Milestone XProtect VMS. |
| `Set-XProtectCertificate` | Sets the certificate to use for a given Milestone XProtect VMS service |
| `Split-VmsConfigItemPath` | Returns the specified part of the Milestone Configuration API path. |
| `Split-VmsDeviceGroupPath` | Splits a "unix-style" device group path into an array of strings representing each node in the hierarchy. |
| `Start-Export` | Starts exporting audio/video from specified devices in the specified format. |
| `Start-VmsHardwareScan` | Starts either an express, or a manual hardware scan on one or more recording servers |
| `Start-VmsRestrictedLiveMode` | Starts a new live media restriction for one or more devices. |
| `Stop-VmsRestrictedLiveMode` | Stops one or more live media restrictions and converts them into a media playback restriction. |
| `Test-Playback` | Tests whether the recording server has recordings at, before, or after the given DateTime. |
| `Test-VmsConnection` | Tests whether there is an active connection to a Milestone XProtect VMS in the current PowerShell session. |
| `Test-VmsLicensedFeature` | Tests whether the provided feature name is available on the connected Milestone XProtect VMS. |
| `Trace-Events` | Subscribes to Milestone events from the Event Server |
| `Update-AlarmLine` | Updates the provided properties on the alarm matching the given id. |
| `Update-Bookmark` | Updates the properties of a bookmark |
| `Update-EvidenceLock` | Updates an evidence lock entry with the changes made to an evidence lock object in the local PowerShell session. |
| `Update-RegisteredService` | Updates Registered Service properties by sending the changes to the Management Server. |
| `Wait-VmsTask` | Polls a Milestone XProtect Task item until the task completes. |
