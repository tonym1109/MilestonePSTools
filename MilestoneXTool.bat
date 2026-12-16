@echo off
setlocal

:: Dossier du toolkit transmis a PowerShell par une VARIABLE D'ENVIRONNEMENT ($env:MT_ROOT),
:: jamais colle dans le texte de la commande : une apostrophe dans le chemin
:: (ex. C:\Users\O'Brien\...) casserait la commande, voire injecterait du code.
set "MT_ROOT=%~dp0"

:: SHOW=1 des qu'une etape visible (extraction, deblocage) a eu lieu : la console reste alors
:: affichee jusqu'au bout. Sinon le lancement est silencieux (aucune fenetre console).
set SHOW=0

:: Si le dossier Dependencies/ n'est pas present mais qu'une archive Dependencies.zip existe,
:: la decompresser automatiquement une seule fois avant de lancer l'application.
if not exist "%~dp0Dependencies\" (
    if exist "%~dp0Dependencies.zip" (
        set SHOW=1
        echo Extraction de Dependencies.zip...
        powershell -NoProfile -ExecutionPolicy Bypass -Command "Add-Type -AssemblyName System.IO.Compression.FileSystem; $base = $env:MT_ROOT; $zip = Join-Path $base 'Dependencies.zip'; $dest = Join-Path $base 'Dependencies'; if (-not (Test-Path $dest) -and (Test-Path $zip)) { [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest) }"
    )
)

:: Si des archives .nupkg sont presentes dans Dependencies/, extraire chaque module manquant.
if exist "%~dp0Dependencies\*.nupkg" (
    rem Les messages ne s'affichent que si une archive est reellement extraite
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Add-Type -AssemblyName System.IO.Compression.FileSystem; $base = $env:MT_ROOT; $deps = Join-Path $base 'Dependencies'; Get-ChildItem -LiteralPath $deps -Filter '*.nupkg' -File | ForEach-Object { $archive = $_.FullName; $name = $_.BaseName; $dest = Join-Path $deps $name; if (-not (Test-Path $dest)) { Write-Host 'Extraction de' $_.Name 'dans' $dest; [System.IO.Compression.ZipFile]::ExtractToDirectory($archive, $dest) } }"
)

:: Deblocage de TOUS les fichiers du projet (telechargement ZIP depuis GitHub)
:: Sans ca, Windows bloque les scripts et les modules PowerShell.
:: Fait UNE SEULE FOIS (fichier temoin .unblocked) : sinon on re-parcourt tout
:: Dependencies\ (le SDK MilestonePSTools, des milliers de fichiers) a chaque lancement.
:: L'updater supprime le temoin apres une mise a jour pour re-debloquer les nouveaux fichiers.
if not exist "%~dp0.unblocked" (
    set SHOW=1
    echo Deblocage initial des fichiers...
    powershell -NoProfile -ExecutionPolicy Bypass -Command ^
        "Get-ChildItem -LiteralPath $env:MT_ROOT -Recurse -File | Unblock-File -ErrorAction SilentlyContinue; Set-Content -LiteralPath (Join-Path $env:MT_ROOT '.unblocked') -Value '' -ErrorAction SilentlyContinue"
)

:: Lancement
:: Rien d'affiche jusque-la : on lance l'application sans console et on ferme cette fenetre.
:: (Bootstrap.ps1 affiche lui-meme ses erreurs dans une boite de dialogue.)
if "%SHOW%"=="0" (
    start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0src\Bootstrap.ps1"
    exit /b 0
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Bootstrap.ps1"

if %errorlevel% neq 0 ( echo. && echo ERREUR code %errorlevel% && pause )
