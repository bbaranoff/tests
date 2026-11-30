# Banc Calypso

## Suivre un lancement

```bash
sudo env QMD_WORKER=0 BANC_OUT_ROOT="$PWD/.banc-runs" bash banc-max.sh
```

Le terminal affiche **Rapport en direct : …/rapport.html** dès le démarrage.
Ouvre ce fichier dans ton navigateur : il s’actualise toutes les deux secondes
et montre le barreau en cours, les verdicts déjà obtenus et les résultats
pytest au fil de l’exécution. Le même fichier devient le rapport final, avec
les liens vers les preuves et les rapports détaillés. En cas d’interruption,
les résultats déjà obtenus restent consultables.

Sans `BANC_OUT_ROOT`, les rapports sont enregistrés sous `/root/banc-max-<date>/`.
En mode campagne, le rapport de tête donne accès au suivi de chaque mode.

## Ouvrir les sources dans RStudio

À la fin du lancement, télécharge **Projet RStudio (.zip)** depuis `rapport.html`
ou récupère `sources-rstudio.zip` dans le dossier du run. Décompresse l’archive,
ouvre `rstudio/Banc-Calypso.Rproj`, puis `rapport.qmd` et clique sur **Render**.

Le projet inclut aussi `rapport.Rmd` pour **Knit**, `analyse.R` pour explorer les
CSV, les résultats par phase et les pièces pytest disponibles (JSON, chronologie,
diagrammes et rapports détaillés). Garde `donnees/` et `preuves/` à côté des
sources pour conserver les liens relatifs. Le QMD principal se rend avec Quarto
sans paquet R ; le Rmd utilise `rmarkdown` et `knitr`.

## Écrire et lancer les nouveaux tests

Ajoute tes fichiers `test_*.py` dans `pytest/`. Les tests sans marqueur de
famille sont découverts automatiquement. Pour lancer uniquement les suites
pytest avec le mode DSP :

```bash
sudo env QMD_WORKER=0 BANC_OUT_ROOT="$PWD/.banc-runs" bash banc-max.sh --dsp --only=pytest
```

Une suite vide est affichée comme **Aucun test sélectionné**.
