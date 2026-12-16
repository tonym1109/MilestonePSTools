@echo off
:: Ancien nom du lanceur (Milestone Toolkit, avant la 5.7.1), garde pour la compatibilite :
:: - les raccourcis existants pointent encore vers ce fichier ;
:: - les versions 5.5.0 a 5.7.0 verifient sa presence dans l'archive de mise a jour et
::   le relancent apres l'installation.
:: Il se contente d'appeler le vrai lanceur.
call "%~dp0Demarrer Milestone XTool.bat" %*
